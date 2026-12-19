BIN := bin/orbler-sidebar

.PHONY: build test clean

# The binary is what pi_sidebar_toggle.sh runs; bin/install builds it from
# source or downloads a release asset.
build:
	go build -o $(BIN) .

test:
	go test ./...

clean:
	rm -rf bin
