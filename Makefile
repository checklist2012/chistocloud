MEOW ?= meow

.PHONY: all test deb ipa clean
all: deb
test:
	$(MAKE) -C tests test
deb:
	$(MEOW) build deb
ipa:
	$(MEOW) build ipa
clean:
	$(MEOW) clean
