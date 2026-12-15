SWIFT ?= swift

.PHONY: all clean
all:
	$(SWIFT) build --scratch-path build
	ln -sf debug/spacesctl build/spacesctl

clean:
	rm -rf build
