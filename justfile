set dotenv-load := false

default:
  @just --list

# Build the Rust SVG-to-PNG static library
build-native:
  cargo build --manifest-path native/dian_media/Cargo.toml --release

# Run the Crystal test suite (builds native library first)
spec *args: build-native
  crystal spec {{args}}

# Run the Marten server locally
run: build-native
  crystal run src/server.cr

# Run Marten management commands (e.g. `just manage migrate`)
manage *args: build-native
  crystal run manage.cr -- {{args}}

# Build release binaries
build: build-native
  mkdir -p bin
  crystal build src/server.cr -o bin/server --release
  crystal build manage.cr -o bin/manage --release

# Build the production Docker image
docker-build tag="dian-reloaded:latest":
  docker build -t {{tag}} .

# Format Crystal sources (excluding generated migrations)
fmt:
  find src spec config -name '*.cr' -not -path 'src/migrations/*' -exec crystal tool format {} +
  crystal tool format manage.cr

# Check Crystal source formatting (excluding generated migrations)
fmt-check:
  find src spec config -name '*.cr' -not -path 'src/migrations/*' -exec crystal tool format --check {} +
  crystal tool format --check manage.cr

# Run Ameba linter
lint:
  ameba ./src/

# Clean build outputs
clean:
  rm -rf bin/ native/dian_media/target/
