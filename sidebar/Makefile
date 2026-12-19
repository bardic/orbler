BIN := bin/orbler-sidebar

.PHONY: build test clean

# The binary is optional: pi_sidebar_toggle.sh falls back to the bash
# renderer (scripts/pi_sidebar.sh) until it exists.
build:
	go build -o $(BIN) .

test:
	go test ./...

clean:
	rm -rf bin
