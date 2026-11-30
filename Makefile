CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra

.PHONY: all release test asan clean

all:
	goose build ddesktop.goose

release:
	@tmp=$$(mktemp /tmp/ddesktop-cc.XXXXXX); \
	printf '#!/bin/sh\nis_link=1\nfor a in "$$@"; do [ "$$a" = "-c" ] && is_link=0; done\nif [ "$$is_link" = 1 ]; then\n  exec %s -Os -ffunction-sections -fdata-sections -fno-unwind-tables -fno-asynchronous-unwind-tables -Wl,--gc-sections -Wl,--as-needed -s "$$@"\nelse\n  exec %s -Os -ffunction-sections -fdata-sections -fno-unwind-tables -fno-asynchronous-unwind-tables "$$@"\nfi\n' "$(CC)" "$(CC)" > "$$tmp" && \
	chmod +x "$$tmp" && \
	GOOSE_CC="$$tmp" goose build ddesktop.goose; \
	rc=$$?; rm -f "$$tmp"; exit $$rc

test:
	goose run test_core.goose
	$(CC) $(CFLAGS) -fsanitize=address,undefined -Ic c/dd_ring.c tests/test_ring.c -o tests/test_ring && ./tests/test_ring

clean:
	rm -f ddesktop tests/test_ring
