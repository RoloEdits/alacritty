export CC := "clang"
export CXX := "clang++"

cflags := "-march=native -O3 -flto=full -ffunction-sections -fdata-sections"

export CFLAGS := cflags
export CXXFLAGS := cflags

export RUSTFLAGS := "-Ctarget-cpu=native -Clinker=clang -Clink-arg=-fuse-ld=lld -Cllvm-args=-enable-dfa-jump-thread -Clink-args=-Wl,--icf=all"

prof_dir := "/tmp/alacritty-pgo"
pwd := shell("pwd")

default: build

build:
	cargo +nightly build -Zbuild-std --release

install:
	cp -f target/release/alacritty ~/.local/bin/

clean:
	cargo clean
	rm -rf {{prof_dir}}
	rm -f tempfile

instrument: clean
	@echo "==> Instrumenting Alacritty..."
	mkdir -p {{prof_dir}}
	RUSTFLAGS="{{RUSTFLAGS}} -Cprofile-generate={{prof_dir}}" \
	cargo +nightly build -Zbuild-std --release

train:
	@echo "==> Generating training data..."
	uv run --script https://codeberg.org/dnkl/foot/raw/commit/037a2f4fa2c6fab014248d62efa8a6e14f617832/scripts/generate-alt-random-writes.py \
	    --scroll --scroll-region --colors-regular --colors-bright \
	    --colors-256 --colors-rgb --attr-bold --attr-italic \
	    --attr-underline --sixel tempfile

	@echo "==> Running Alacritty: Foot Stress Test..."
	LLVM_PROFILE_FILE="{{prof_dir}}/foot-%m-%p.profraw" \
	./target/release/alacritty -e sh -c "cat tempfile && sleep 2"

	@echo "==> Running Alacritty to consume training data..."
	# Alacritty uses -e to execute a command
	LLVM_PROFILE_FILE="{{prof_dir}}/alacritty-%m-%p.profraw" \
	./target/release/alacritty -e kitten __benchmark__ --render

	@echo "==> Running vtebench (Raw Parser Throughput)..."
	# We run the 'bench' command of vtebench to flood the terminal with data
	LLVM_PROFILE_FILE="{{prof_dir}}/vte-%m-%p.profraw" \
	./target/release/alacritty -e sh -c "cd ../vtebench && ./target/release/vtebench"

	@echo "==> Cleaning up..."
	rm tempfile

merge:
	@echo "==> Merging profile data..."
	llvm-profdata merge -o {{prof_dir}}/merged.profdata {{prof_dir}}/*.profraw

opt:
	@echo "==> Building optimized binary..."
	RUSTFLAGS="{{RUSTFLAGS}} -Cprofile-use={{prof_dir}}/merged.profdata -Clink-args=-Wl,--icf=all" \
	cargo +nightly build -Zbuild-std --release

pgo: instrument train merge opt
	@echo "==> Alacritty PGO Build Complete."
