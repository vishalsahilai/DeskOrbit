.PHONY: bootstrap build test package verify assets project clean
bootstrap: ; @scripts/bootstrap.sh
build: ; @scripts/build.sh
test: ; @scripts/test-safety.sh && scripts/test.sh
package: ; @scripts/package.sh
verify: ; @scripts/verify.sh
assets: ; @scripts/generate-assets.sh
project: ; @xcodegen generate
clean: ; @scripts/clean.sh
