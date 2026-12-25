# csvasm

A small CSV inspector for the command line

## Build

```sh
make         # build ./csvasm if the source changed
make build   # always assemble and link again
make test    # run the tests
make run     # show info about tests/people.csv
make debug   # build ./csvasm-debug and open it in lldb
make clean   # delete the built files
```

On Apple Silicon the program runs through Rosetta 2
(`softwareupdate --install-rosetta`).

## Use

```console
$ ./csvasm headers tests/people.csv
1  name
2  city
3  note

$ ./csvasm info tests/people.csv
bytes:       2028
columns:     3
rows:        100
uneven rows: 0

$ ./csvasm count tests/people.csv
100

$ ./csvasm select city tests/people.csv | head -3
city
"Paris, France"
Oslo

$ ./csvasm select 1 tests/people.csv | head -3
name
Анна
Bob

$ cat tests/people.csv | ./csvasm count
100

$ ./csvasm count - < tests/people.csv
100

$ ./csvasm --help
usage: csvasm <command> [file]

  info [file]             show size, columns and rows
  headers [file]          list the column names with their numbers
  count [file]            count the rows, without the header
  select <column> [file]  print one column, by name or number

With no file, or with -, csvasm reads standard input.
```

| Command                  | What it does                       |
| ------------------------ | ---------------------------------- |
| `info [file]`            | size, columns, rows, uneven rows   |
| `headers [file]`         | column names with numbers          |
| `count [file]`           | number of rows, without the header |
| `select <column> [file]` | one column, by name or number      |

Without a file, or with `-`, csvasm reads standard input.
An uneven row has more or fewer fields than the header.

## Debug

`make debug` builds `./csvasm-debug`, opens it in lldb and stops at `main`.
Then type these commands at the `(lldb)` prompt:

```
# Most important
si                         # stepi: run one instruction, step into a call
ni                         # nexti: run one instruction, step over a call
b next_field               # set a breakpoint at a label
b csvasm.asm:453           # set a breakpoint at a line (needs the -g build)
r                          # run the program again from the start
c                          # continue to the next breakpoint
reg read                   # show all registers
reg read rbx r12 r13 r15   # show only the parser registers
x/s $rbx                   # show memory as text
x/4gx $rsp                 # show 4 values from the top of the stack
di -p -c 4 -F intel        # show the next 4 instructions
bt                         # show the call stack

# Also useful
s                          # run one source line, step into a call
n                          # run one source line, step over a call
finish                     # run until the function returns
mem read -fY -c32 $rbx     # show 32 bytes as hex and text
br l                       # list the breakpoints
br del 1                   # delete breakpoint 1
q                          # quit lldb
```

If `finish` fails with `Could not create return address breakpoint`, set a
breakpoint on the line after the call and use `c`.

In VS Code with the CodeLLDB extension, press F5 to debug in the editor.

## CSV rules

- The first record is the header, and the separator is a comma.
- Quoted fields may contain commas, newlines and `""` for a quote.
- LF and CRLF line endings, a UTF-8 BOM and blank lines are handled.
- The whole input is loaded into memory.
