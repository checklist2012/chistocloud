CC ?= cc
BUILD := build
CORE := $(wildcard ../core/*.c)
CORE_HEADERS := $(wildcard ../core/*.h)
CFLAGS ?= -std=c99 -g -O1 -Wall -Wextra -Werror -I../core
LDLIBS ?= -lssl -lcrypto -lz -lpthread -lm
TESTS := $(patsubst test_%.c,$(BUILD)/test_%,$(wildcard test_*.c))

.PHONY: all test clean
all: test
test: $(TESTS)
	@set -e; for test in $(TESTS); do echo "$$test"; (cd .. && "$(CURDIR)/$$test"); done

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/test_%: test_%.c $(CORE) $(CORE_HEADERS) | $(BUILD)
	$(CC) $(CFLAGS) $(CORE) $< -o $@ $(LDLIBS)

clean:
	rm -rf $(BUILD)
