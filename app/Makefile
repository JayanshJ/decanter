# Convenience targets; build.sh does the real work.
.PHONY: all build app test check self-test screenshot clean

all: app

build:
	swift build -c release

app:
	./build.sh

test:
	swift test

check: build
	.build/release/Decanter --check

self-test: build
	.build/release/Decanter --self-test

screenshot: build
	.build/release/Decanter --screenshot shots/now.png

clean:
	rm -rf .build build shots
