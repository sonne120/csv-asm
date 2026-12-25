ifeq ($(shell uname -s),Darwin)
NASMFLAGS    = -f macho64 --gprefix _ --before 'build_version macos, 11, 0'
LDFLAGS      = -arch x86_64 -mmacosx-version-min=11.0
DEBUGGER     = lldb -o 'breakpoint set --name main' -o run --
UNQUARANTINE = xattr -d com.apple.quarantine
else
NASMFLAGS    = -f elf64
LDFLAGS      = -no-pie -z noexecstack
DEBUGGER     = gdb -ex 'break main' -ex run --args
UNQUARANTINE = true
endif
	
csvasm: csvasm.o
	clang $(LDFLAGS) -o $@ $<

csvasm.o: csvasm.asm
	nasm $(NASMFLAGS) -o $@ $<

test: csvasm
	@$(UNQUARANTINE) csvasm 2>/dev/null || true
	bash tests/run.sh

csvasm-debug: csvasm.asm
	nasm $(NASMFLAGS) -g -F dwarf -o csvasm-debug.o $<
	$(CC) $(LDFLAGS) -o $@ csvasm-debug.o

debug: csvasm-debug
	@$(UNQUARANTINE) csvasm-debug 2>/dev/null || true
	$(DEBUGGER) ./csvasm-debug info tests/people.csv
	
clean:
	rm -f csvasm csvasm.o csvasm-debug csvasm-debug.o

build:
	nasm $(NASMFLAGS) csvasm.asm -o csvasm.o
	clang $(LDFLAGS) -o csvasm csvasm.o

run: csvasm
	@$(UNQUARANTINE) csvasm 2>/dev/null || true
	./csvasm info tests/people.csv

.PHONY: build run test debug clean
