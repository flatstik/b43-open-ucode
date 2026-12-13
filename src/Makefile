# The open ucode, built with b43-masm (aleferri/b43-tools, macroassembler/). B43MASM: the assembler's path.
B43MASM ?= b43-masm

all: ucode42.fw ucode30.fw

ucode42.fw: ucode.masm *.inc
	$(B43MASM) ucode.masm $@ -r 42 -D COREREV=42 -W -s

ucode30.fw: ucode.masm *.inc
	$(B43MASM) ucode.masm $@ -r 30 -D COREREV=30 -W -s

# the published builds in ../firmware are these bytes
check: all
	cmp ucode42.fw ../firmware/ucode42.fw
	cmp ucode30.fw ../firmware/ucode30.fw
	@echo "the builds equal ../firmware"

clean:
	rm -f ucode42.fw ucode30.fw

.PHONY: all check clean
