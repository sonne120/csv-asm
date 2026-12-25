; Registers used by the parser:
;   rbx - next unread byte
;   r15 - end of the input
;   r12 - start of the current field (quotes included)
;   r13 - length of the current field
; main saves rbx and r12-r15, so the commands can use them.

default rel

extern printf, puts, fdopen, fwrite, fputc, fflush, strcmp, strlen, strtoul
extern open, read, realloc, malloc, err, errx

global main

%define FIRST_CAP  65536        ; first buffer size
%define MAX_READ   0x40000000   ; macOS read() fails above INT_MAX

; How a field ended
%define END_COMMA  0
%define END_LINE   1
%define END_FILE   2

section .bss
argc:       resq 1
column_arg: resq 1              ; argument of "select", then one name from it
wanted:     resq 1              ; numbers of the columns to print
wanted_count: resq 1
columns:    resq 1              ; columns in the header
fields:     resq 1              ; start and length of each field in a row
file_name:  resq 1              ; for error messages
first:      resq 1              ; start of the header
input_size: resq 1              ; bytes read, BOM included
scratch:    resq 1              ; one decoded field
bad_quote:  resb 1              ; 1 = unclosed quote
out_file:   resq 1 

section .data
align 8
; name, handler, 1 = takes a column
commands:
    dq name_info,    cmd_info,    0
    dq name_headers, cmd_headers, 0
    dq name_count,   cmd_count,   0
    dq name_select,  cmd_select,  1
    dq 0

name_info:    db "info", 0
name_headers: db "headers", 0
name_count:   db "count", 0
name_select:  db "select", 0
opt_help:     db "--help", 0
dash:         db "-", 0
stdin_name:   db "stdin", 0
empty_field:  db '""', 0
write_mode:   db "w", 0

usage:
    db "usage: csvasm <command> [file]", 10
    db 10
    db "  info [file]             show size, columns and rows", 10
    db "  headers [file]          list the column names with their numbers", 10
    db "  count [file]            count the rows, without the header", 10
    db "  select <columns> [file] print columns, by name or number: name,3", 10
    db 10
    db "With no file, or with -, csvasm reads standard input.", 0

fmt_string:   db "%s", 0
fmt_count:    db "%lu", 10, 0
fmt_header:   db "%lu  %s", 10, 0
fmt_info:     db "bytes:       %lu", 10
              db "columns:     %lu", 10
              db "rows:        %lu", 10
              db "uneven rows: %lu", 10, 0
msg_usage:    db "bad arguments, try: csvasm --help", 0
msg_column:   db "no such column: %s", 0
msg_quote:    db "%s: a quoted field is never closed", 0
msg_memory:   db "out of memory", 0
msg_output:   db "cannot write the output", 0

section .text

; int main(int argc, char **argv)
main:
    push    rbp
    mov     rbp, rsp
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 8              ; align the stack

    movsxd  rdi, edi
    mov     [argc], rdi
    mov     r14, rsi            ; r14 = argv
    cmp     rdi, 2
    jl      bad_usage

    mov     rdi, [r14 + 8]
    lea     rsi, [opt_help]
    call    strcmp
    test    eax, eax
    jnz     .find
    lea     rdi, [usage]
    call    puts
    jmp     .finish

; Find the command.
.find:
    lea     r12, [commands]
.next_command:
    mov     rsi, [r12]
    test    rsi, rsi
    jz      bad_usage
    mov     rdi, [r14 + 8]
    call    strcmp
    test    eax, eax
    jz      .found
    add     r12, 24
    jmp     .next_command

.found:
    mov     r13d, 2             ; r13 = next argument
    cmp     qword [r12 + 16], 0
    je      .file_arg
    cmp     r13, [argc]
    jge     bad_usage
    mov     rax, [r14 + r13*8]
    mov     [column_arg], rax
    inc     r13

.file_arg:
    xor     edi, edi            ; no file name = stdin
    cmp     r13, [argc]
    jge     .load
    mov     rdi, [r14 + r13*8]
    inc     r13
    cmp     r13, [argc]
    jl      bad_usage           ; too many arguments
.load:
    mov     r14, [r12 + 8]      ; r14 = handler
    call    load_input
    call    r14

    cmp     byte [bad_quote], 0
    je      .finish
    mov     edi, 1
    lea     rsi, [msg_quote]
    mov     rdx, [file_name]
    xor     eax, eax
    call    errx

.finish:
    xor     edi, edi
    call    fflush             ; catch write errors
    test    eax, eax
    jnz     .output_error
    xor     eax, eax
    add     rsp, 8
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    ret
.output_error:
    mov     edi, 1
    lea     rsi, [msg_output]
    xor     eax, eax
    call    err

; Reached only from _main, so the stack is aligned.
bad_usage:
    mov     edi, 2
    lea     rsi, [msg_usage]
    xor     eax, eax
    call    errx

; commands

; Print the size, columns, rows and uneven rows.
cmd_info:
    push    r14
    push    rbp
    sub     rsp, 8
    xor     r14d, r14d          ; rows
    xor     ebp, ebp            ; uneven rows
    call    count_header
    push    rax                 ; [rsp + 8] = columns
    sub     rsp, 8
.row:
    call    start_record
    jc      .print
    inc     r14
    call    count_fields
    cmp     rax, [rsp + 8]
    je      .row
    inc     rbp
    jmp     .row
.print:
    lea     rdi, [fmt_info]
    mov     rsi, [input_size]
    mov     rdx, [rsp + 8]
    mov     rcx, r14
    mov     r8, rbp
    xor     eax, eax
    call    printf
    add     rsp, 24
    pop     rbp
    pop     r14
    ret

; Print "number  name" for every column.
cmd_headers:
    push    r14
    xor     r14d, r14d
    call    start_record
    jc      .done
.field:
    call    next_field
    push    rax
    sub     rsp, 8
    inc     r14
    call    decode_field
    lea     rdi, [fmt_header]
    mov     rsi, r14
    mov     rdx, rax
    xor     eax, eax
    call    printf
    add     rsp, 8
    pop     rax
    test    eax, eax            ; 0 = comma: more fields
    jz      .field
.done:
    pop     r14
    ret

; Print the number of rows.
cmd_count:
    push    r14
    xor     r14d, r14d
    call    count_header
.row:
    call    start_record
    jc      .print
    inc     r14
    call    count_fields
    jmp     .row
.print:
    lea     rdi, [fmt_count]
    mov     rsi, r14
    xor     eax, eax
    call    printf
    pop     r14
    ret

; Print the wanted columns with their header. Fields keep their quotes.
cmd_select:
    push    r14
    push    rbp
    sub     rsp, 8
    call    parse_columns
    mov     edi, 1              ; open descriptor 1: the name of the stdout
    lea     rsi, [write_mode]   ; variable differs on macOS and Linux
    call    fdopen
    test    rax, rax
    jz      .no_output
    mov     [out_file], rax
    mov     rbx, [first]
.row:
    call    start_record
    jc      .done
    xor     ebp, ebp            ; rbp = fields read in this row
.field:                         ; remember where each field is
    call    next_field
    cmp     rbp, [columns]
    jae     .counted            ; more fields than the header has
    mov     rcx, rbp
    shl     rcx, 4
    add     rcx, [fields]
    mov     [rcx], r12
    mov     [rcx + 8], r13
.counted:
    inc     rbp
    test    eax, eax
    jz      .field

    xor     r14d, r14d          ; r14 = index in wanted
.column:
    test    r14, r14
    jz      .lookup
    mov     edi, ','
    mov     rsi, [out_file]
    call    fputc
.lookup:
    mov     rax, [wanted]
    mov     rax, [rax + r14*8]  ; column number, from 1
    cmp     rax, rbp
    ja      .empty              ; the row is too short
    dec     rax
    shl     rax, 4
    add     rax, [fields]
    mov     rdi, [rax]
    mov     rdx, [rax + 8]
    test    rdx, rdx
    jnz     .write
.empty:
    cmp     qword [wanted_count], 1
    jne     .next
    lea     rdi, [empty_field]  ; a bare empty line would not be a record
    mov     edx, 2
.write:
    mov     esi, 1
    mov     rcx, [out_file]
    call    fwrite
.next:
    inc     r14
    cmp     r14, [wanted_count]
    jb      .column
    mov     edi, 10
    mov     rsi, [out_file]
    call    fputc
    jmp     .row
.done:
    add     rsp, 8
    pop     rbp
    pop     r14
    ret
.no_output:
    mov     edi, 1
    lea     rsi, [msg_output]
    xor     eax, eax
    call    err

; Fill wanted from column_arg: one column, or several separated by commas.
; A header with the whole name wins, so "a,b" can still name one column.
parse_columns:
    push    r14
    push    rbp
    sub     rsp, 8
    mov     rdi, [column_arg]
    call    strlen
    lea     rdi, [rax*8 + 8]    ; room for one number per character
    call    malloc
    test    rax, rax
    jz      no_memory
    mov     [wanted], rax
    call    find_column         ; the whole argument first
    test    rax, rax
    jz      .list
    mov     rcx, [wanted]
    mov     [rcx], rax
    mov     qword [wanted_count], 1
    jmp     .found

.list:
    mov     r14, [column_arg]   ; r14 = the rest of the list
.name:
    mov     [column_arg], r14
    xor     ebp, ebp            ; rbp = 1 if a comma follows the name
.scan:
    mov     al, [r14]
    test    al, al
    jz      .find
    inc     r14
    cmp     al, ','
    jne     .scan
    mov     byte [r14 - 1], 0   ; end the name at the comma
    mov     ebp, 1
.find:
    call    find_column
    test    rax, rax
    jz      .missing
    mov     rcx, [wanted]
    mov     rdx, [wanted_count]
    mov     [rcx + rdx*8], rax
    inc     qword [wanted_count]
    test    ebp, ebp
    jnz     .name

.found:
    mov     rbx, [first]
    call    count_header
    mov     [columns], rax
    shl     rax, 4
    mov     rdi, rax
    call    malloc
    test    rax, rax
    jz      no_memory
    mov     [fields], rax
    add     rsp, 8
    pop     rbp
    pop     r14
    ret
.missing:
    mov     edi, 1
    lea     rsi, [msg_column]
    mov     rdx, [column_arg]
    xor     eax, eax
    call    errx

; rax = number of the column named by column_arg, or 0 if there is none.
; A name wins over a number.
find_column:
    push    r14
    push    rbp
    sub     rsp, 8
    xor     r14d, r14d
    mov     rbx, [first]
    call    start_record
    jc      .missing
.field:
    call    next_field
    mov     ebp, eax
    inc     r14
    call    decode_field
    mov     rdi, rax
    mov     rsi, [column_arg]
    call    strcmp
    test    eax, eax
    jz      .by_name
    test    ebp, ebp
    jz      .field

    ; Not a name: digits only (strtoul also takes signs and spaces).
    mov     rdi, [column_arg]
    mov     rsi, rdi
.digit:
    movzx   eax, byte [rsi]
    inc     rsi
    test    eax, eax
    jz      .number
    sub     eax, '0'
    cmp     eax, 9
    ja      .missing
    jmp     .digit
.number:
    xor     esi, esi
    mov     edx, 10
    call    strtoul            ; 0 if empty, huge on overflow
    cmp     rax, r14
    jbe     .return             ; 0 already means "none"
.missing:
    xor     eax, eax
    jmp     .return
.by_name:
    mov     rax, r14
.return:
    add     rsp, 8
    pop     rbp
    pop     r14
    ret

; parser

; Skip blank lines. CF = 1 if no records are left.
start_record:
    cmp     rbx, r15
    jae     .none
    cmp     byte [rbx], 10
    je      .skip
    cmp     byte [rbx], 13
    jne     .record
    lea     rax, [rbx + 1]      ; CR is blank only before LF or the end
    cmp     rax, r15
    je      .skip
    cmp     byte [rax], 10
    jne     .record
.skip:
    inc     rbx
    jmp     start_record
.record:
    clc
    ret
.none:
    stc
    ret

; Read one field: r12 = start, r13 = length, eax = END_*.
next_field:
    mov     r12, rbx
    cmp     rbx, r15
    jae     .end_file
    cmp     byte [rbx], '"'
    jne     .plain
    inc     rbx

; In quotes: commas and newlines are data, "" is one quote.
.quoted:
    cmp     rbx, r15
    jae     .unclosed
    mov     al, [rbx]
    inc     rbx
    cmp     al, '"'
    jne     .quoted
    cmp     rbx, r15
    jae     .end_file
    cmp     byte [rbx], '"'
    jne     .plain              ; that was the closing quote
    inc     rbx
    jmp     .quoted

.plain:
    cmp     rbx, r15
    jae     .end_file
    mov     al, [rbx]
    cmp     al, ','
    je      .end_comma
    cmp     al, 10
    je      .end_line
    inc     rbx
    jmp     .plain

.end_comma:
    mov     r13, rbx
    sub     r13, r12
    inc     rbx
    mov     eax, END_COMMA
    ret
.end_line:
    mov     r13, rbx
    sub     r13, r12
    inc     rbx
    mov     eax, END_LINE
    jmp     .trim_cr
.unclosed:
    mov     byte [bad_quote], 1
.end_file:
    mov     r13, rbx
    sub     r13, r12
    mov     eax, END_FILE
.trim_cr:                       ; CRLF files: the CR is not part of the field
    test    r13, r13
    jz      .return
    cmp     byte [r12 + r13 - 1], 13
    jne     .return
    dec     r13
.return:
    ret

; Read the rest of the record. rax = fields read.
count_fields:
    push    r14
    xor     r14d, r14d
.field:
    call    next_field
    inc     r14
    test    eax, eax
    jz      .field
    mov     rax, r14
    pop     r14
    ret

; Read the header. rax = columns, 0 for empty input.
count_header:
    call    start_record
    jnc     count_fields
    xor     eax, eax
    ret

; Copy the field to scratch without quotes. rax = scratch, ends with 0.
decode_field:
    mov     rax, [scratch]
    mov     rdi, rax
    mov     rsi, r12
    lea     rdx, [r12 + r13]
    xor     ecx, ecx            ; ecx = 1 inside quotes
    cmp     rsi, rdx
    jae     .done
    cmp     byte [rsi], '"'
    jne     .copy
    mov     ecx, 1
    inc     rsi
.copy:
    cmp     rsi, rdx
    jae     .done
    mov     r8b, [rsi]
    inc     rsi
    test    ecx, ecx
    jz      .store
    cmp     r8b, '"'
    jne     .store
    cmp     rsi, rdx
    jae     .done
    cmp     byte [rsi], '"'
    jne     .close
    inc     rsi                 ; "" becomes one quote
.store:
    mov     [rdi], r8b
    inc     rdi
    jmp     .copy
.close:
    xor     ecx, ecx
    jmp     .copy
.done:
    mov     byte [rdi], 0
    ret

;input

; Read all input. rdi = file name, 0 = stdin.
; Sets rbx, r15, first, input_size, scratch and file_name.
load_input:
    push    r12
    push    r13
    push    r14
    lea     rax, [stdin_name]
    mov     [file_name], rax
    xor     r12d, r12d          ; r12 = fd, 0 = stdin
    test    rdi, rdi
    jz      .start
    mov     r13, rdi
    lea     rsi, [dash]
    call    strcmp
    test    eax, eax
    jz      .start
    mov     [file_name], r13
    mov     rdi, r13
    xor     esi, esi            ; O_RDONLY
    xor     eax, eax
    call    open
    test    eax, eax
    js      .failed
    mov     r12d, eax

.start:
    xor     ebx, ebx            ; rbx = buffer
    xor     r13d, r13d          ; r13 = capacity
    xor     r15d, r15d          ; r15 = bytes read
.more:
    cmp     r15, r13
    jb      .read
    add     r13, r13            ; full: double the buffer
    jnz     .grow
    mov     r13d, FIRST_CAP
.grow:
    mov     rdi, rbx
    mov     rsi, r13
    call    realloc
    test    rax, rax
    jz      no_memory
    mov     rbx, rax
.read:
    mov     edi, r12d
    lea     rsi, [rbx + r15]
    mov     rdx, r13
    sub     rdx, r15
    mov     eax, MAX_READ
    cmp     rdx, rax
    cmova   rdx, rax
    call    read
    test    rax, rax
    js      .failed
    jz      .loaded
    add     r15, rax
    jmp     .more

.loaded:
    mov     [input_size], r15
    lea     rdi, [r15 + 1]
    call    malloc
    test    rax, rax
    jz      no_memory
    mov     [scratch], rax

    ; Skip a UTF-8 BOM (EF BB BF).
    mov     rax, r15
    add     r15, rbx            ; r15 = end of the input
    cmp     rax, 3
    jb      .no_bom
    cmp     word [rbx], 0xBBEF
    jne     .no_bom
    cmp     byte [rbx + 2], 0xBF
    jne     .no_bom
    add     rbx, 3
.no_bom:
    mov     [first], rbx
    pop     r14
    pop     r13
    pop     r12
    ret

.failed:
    mov     edi, 1
    lea     rsi, [fmt_string]
    mov     rdx, [file_name]
    xor     eax, eax
    call    err                ; adds the system error text

; Jumped to with an aligned stack.
no_memory:
    mov     edi, 1
    lea     rsi, [msg_memory]
    xor     eax, eax
    call    errx
