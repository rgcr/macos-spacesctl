SWIFT ?= swift
BINDIR ?= $(HOME)/.local/bin
CONFIGDIR ?= $(HOME)/.config/spacesctl
export VERSION

.PHONY: all install uninstall clean
all:
	@mkdir -p build
	@version=$${VERSION:-$$(git describe --tags --match 'v[0-9]*' --always --dirty 2>/dev/null || printf dev)}; \
	version=$${version#v}; \
	case "$$version" in *[!a-zA-Z0-9._+-]*|'') echo 'Invalid VERSION' >&2; exit 1 ;; esac; \
	printf '#define SPACESCTL_VERSION "%s"\n' "$$version" > build/version.h.tmp; \
	if ! cmp -s build/version.h.tmp build/version.h; then mv build/version.h.tmp build/version.h; \
	else rm build/version.h.tmp; fi
	$(SWIFT) build --scratch-path build
	ln -sf debug/spacesctl build/spacesctl

install: all
	install -d "$(BINDIR)"
	install -m 755 build/spacesctl "$(BINDIR)/spacesctl"
	install -d "$(CONFIGDIR)"
	@if [ ! -e "$(CONFIGDIR)/config.toml" ] && [ ! -L "$(CONFIGDIR)/config.toml" ]; then \
		install -m 644 config.example.toml "$(CONFIGDIR)/config.toml"; \
	fi

uninstall:
	rm -f "$(BINDIR)/spacesctl"

clean:
	rm -rf build
