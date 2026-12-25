#!/bin/bash
cd "$(dirname "$0")" || exit 1
total=0
failed=0

# check <name> <expected exit code> <expected output> <input> <csvasm arguments...>
check() {
    local name=$1 want_code=$2 want=$3 input=$4 got code
    shift 4
    got=$(printf '%s' "$input" | ../csvasm "$@" 2>&1)
    code=$?
    ((total += 1))
    if [[ $got != "$want" || $code != "$want_code" ]]; then
        ((failed += 1))
        echo "FAIL $name (exit $code, wanted $want_code)"
        diff <(echo "$want") <(echo "$got")    # < wanted, > got
    fi
}

# Reading a file
check "headers" 0 $'1  name\n2  city\n3  note' '' headers people.csv
check "count"   0 100 '' count people.csv
check "info"    0 $'bytes:       2028\ncolumns:     3\nrows:        100\nuneven rows: 0' '' info people.csv

# Quoted fields
sample='name,city,note
Анна,"Paris, France","says ""hi"""
Bob,Oslo,
"Eve","two
lines",x
'
check "select by name"     0 $'city\n"Paris, France"\nOslo\n"two\nlines"' "$sample" select city
check "select by number"   0 $'name\nАнна\nBob\n"Eve"'                    "$sample" select 1
check "select empty field" 0 $'note\n"says ""hi"""\n""\nx'                "$sample" select note
check "quoted header"      0 $'1  a,b\n2  say "x"' $'"a,b","say ""x"""\n' headers
check "select quoted name" 0 $'"a,b"\n1'           $'"a,b",c\n1,2\n'      select a,b
check "quote inside plain" 0 1                     $'a,b\n5" pipe,2\n'    count

# Several columns
check "two columns"       0 $'name,note\nАнна,"says ""hi"""\nBob,\n"Eve",x' "$sample" select name,note
check "order and numbers" 0 $'note,name\n"says ""hi""",Анна\n,Bob\nx,"Eve"' "$sample" select 3,1
check "name and number"   0 $'city,name\n"Paris, France",Анна\nOslo,Bob\n"two\nlines","Eve"' "$sample" select city,1
check "column twice"      0 $'a,a\n1,1'      $'a,b\n1,2\n'           select a,a
check "all fields empty"  0 $'a,b\n,'        $'a,b\n,\n'             select a,b
check "short row in list" 0 $'c,a\n,1\n6,4'  $'a,b,c\n1\n4,5,6\n'    select c,a
check "long row in list"  0 $'b,a\n2,1'      $'a,b\n1,2,3\n'         select b,a
check "whole name wins"   0 $'"a,b"\n3'      $'a,b,"a,b"\n1,2,3\n'   select a,b

# Unusual input
check "stdin"             0 1          $'a,b\n1,2\n'                   count
check "dash is stdin"     0 1          $'a,b\n1,2\n'                   count -
check "no final newline"  0 $'b\n2'    $'a,b\n1,2'                     select b
check "CRLF"              0 $'b\n2'    $'a,b\r\n1,2\r\n'               select b
check "BOM"               0 $'a\n1'    $'\357\273\277a,b\n1,2\n'       select a
check "blank lines"       0 2          $'a,b\n\n1,2\r\n\r\n3,4\n\n'    count
check "short row"         0 $'b\n""\n4' $'a,b\n1\n3,4\n'               select b
check "uneven rows"       0 $'bytes:       13\ncolumns:     2\nrows:        2\nuneven rows: 1' $'a,b\n1\n3,4\n\n\n\n' info
check "name beats number" 0 $'2\n8'    $'x,y,2\n7,9,8\n'               select 2
check "trailing comma"    0 $'1  a\n2  ' $'a,\n'                       headers
check "empty input"       0 0          ''                              count

# Errors
usage='csvasm: bad arguments, try: csvasm --help'
check "unclosed quote"  1 $'csvasm: stdin: a quoted field is never closed\n1' $'a\n"b\n' count
check "unknown column"  1 'csvasm: no such column: zip' $'a,b\n' select zip
check "column zero"     1 'csvasm: no such column: 0'   $'a,b\n' select 0
check "column too big"  1 'csvasm: no such column: 3'   $'a,b\n' select 3
check "column overflow" 1 'csvasm: no such column: 99999999999999999999999' $'a,b\n' select 99999999999999999999999
check "unknown in list" 1 'csvasm: no such column: zip' $'a,b\n' select a,zip
check "empty in list"   1 'csvasm: no such column: '    $'a,b\n' select a,
check "missing file"    1 'csvasm: nope.csv: No such file or directory' '' count nope.csv
check "directory"       1 'csvasm: .: Is a directory'   '' count .
check "no command"      2 "$usage" ''
check "unknown command" 2 "$usage" '' frob
check "extra argument"  2 "$usage" '' count a b

# More input than the first 64 KiB buffer holds
big=$(awk 'BEGIN { print "id,square"; for (i = 1; i <= 200000; i++) printf "%d,%.0f\n", i, i * i }')
check "large count"  0 200000 "$big" count
check "large select" 0 "$(cut -d, -f2 <<< "$big")" "$big" select square
check "large select both" 0 "$big" "$big" select id,square

echo "$((total - failed)) of $total tests passed"
((failed == 0))
