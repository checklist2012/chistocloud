.PHONY: all test deb ipa clean
all:
	OVERTONE_AUTO_INSTALL=0 bash build.sh
test:
	$(MAKE) -C tests test
deb ipa: all
clean:
	rm -rf build
