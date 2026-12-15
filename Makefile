SWIFT ?= swift
BINDIR ?= $(HOME)/.local/bin

.PHONY: all install uninstall clean
all:
	$(SWIFT) build --scratch-path build
	ln -sf debug/spacesctl build/spacesctl

install: all
	install -d "$(BINDIR)"
	install -m 755 build/spacesctl "$(BINDIR)/spacesctl"

uninstall:
	rm -f "$(BINDIR)/spacesctl"

clean:
	rm -rf build
