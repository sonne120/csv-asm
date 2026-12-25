csvasm: csvasm.o
	clang -arch x86_64 -mmacosx-version-min=11.0 -o $@ $<

csvasm.o: csvasm.asm
	nasm -f macho64 -o $@ $<

test: csvasm
	bash tests/run.sh

csvasm-debug: csvasm.asm
	nasm -f macho64 -g -F dwarf -o csvasm-debug.o $<
	clang -arch x86_64 -mmacosx-version-min=11.0 -o $@ csvasm-debug.o

debug: csvasm-debug
	lldb -o 'breakpoint set --name main' -o run -- ./csvasm-debug info tests/people.csv

clean:
	rm -f csvasm csvasm.o csvasm-debug csvasm-debug.o

build:
	nasm -f macho64 csvasm.asm -o csvasm.o
	clang -arch x86_64 -o csvasm csvasm.o

run: csvasm
	./csvasm info tests/people.csv

.PHONY: build run test debug clean
