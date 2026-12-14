# Every command run on the whole repository, from Linux. The gate's logic is Swift, Gate's `gate`.
.PHONY: test quick format gate

export PATH := $(HOME)/.local/share/swiftly/bin:$(PATH)
package = --package-path Gate

# the whole gate, the Mac given by its ssh host: OneRPC's layout, build, Kotlin lint and tests, then every app's tests
# on Linux and on the Mac. A failing check ends it; every test step runs, and the last line names each that failed.
# A tree that passed once is recorded and not run again. What runs the steps is tested before it is trusted with them
test: gate
	$(if $(mac),,$(error want the Mac by its ssh host: make test mac=<host>))
	swift test $(package)
	Gate/.build/debug/gate test "$(mac)"

# a writer's own check, no gate: every check, and the test steps that read a path changed since the branch left
# main; it records nothing
quick: gate
	$(if $(mac),,$(error want the Mac by its ssh host: make quick mac=<host>))
	swift test $(package)
	Gate/.build/debug/gate quick "$(mac)"

# rewrites the layout of the Swift and the Kotlin written by hand
format: gate
	Gate/.build/debug/gate format

gate:
	swift build $(package) --product gate
