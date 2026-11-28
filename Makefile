.PHONY: app test icon clean
app:
	./scripts/build-app.sh
test:
	swift test
icon:
	swift scripts/make-icon.swift
clean:
	rm -rf build .build
