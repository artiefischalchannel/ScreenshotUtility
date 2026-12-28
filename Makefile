.PHONY: build app run clean

build:
	swift build

app:
	bash Scripts/build-app.sh

run:
	swift run SnipGoat

clean:
	rm -rf .build dist
