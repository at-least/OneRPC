# Every command run on the whole repository, from Linux. The gate's logic is Swift, Gate's `gate`.
.PHONY: test format gate

export PATH := $(HOME)/.local/share/swiftly/bin:$(PATH)
package = --package-path Gate

# the gate, the Mac given by its ssh host: OneRPC's layout, build, Kotlin lint and tests, then every app's tests on
# Linux and on the Mac. A failing check ends it; every test step it runs runs to its end, and the last line names each
# that failed. Before each commit: every check, and the test steps that read a file changed since the last tree every
# step passed for (on main, the files not yet committed). all=1, after several commits and before a tag: every step,
# and the tree recorded, so that a run on it again runs nothing. What runs the steps is tested before it is trusted
test: gate
	$(if $(mac),,$(error want the Mac by its ssh host: make test mac=<host>, or make test all=1 mac=<host>))
	swift test $(package)
	Gate/.build/debug/gate $(if $(all),all,changed) "$(mac)"

# rewrites the layout of the Swift and the Kotlin written by hand
format: gate
	Gate/.build/debug/gate format

gate:
	swift build $(package) --product gate
