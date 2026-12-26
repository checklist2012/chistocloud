MEOW ?= meow

.PHONY: all test deb ipa clean

all: deb ipa

test:
	$(MAKE) -C tests test

deb:
	$(MEOW) build deb-armv7 deb-arm64

ipa:
	$(MEOW) build ipa-armv7 ipa-arm64

clean:
	$(MEOW) clean
