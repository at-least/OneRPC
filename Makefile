# Every command run on the whole repository, from Linux: `gate` (on the PATH, OneGate's) runs Gate's program.
.PHONY: test format

export PATH := $(HOME)/.local/share/swiftly/bin:$(PATH)

# the gate, the Mac given by its ssh host: OneRPC's layout, build, Kotlin lint and tests, then every app's tests on
# Linux and on the Mac. A failing check ends it; every test step it runs runs to its end, and the last line names each
# that failed. Before each commit: every check, and the test steps that read a file changed since the last commit every
# step passed for. all=1, after several commits and before a tag: every step, and the tree recorded, so that a run on it
# again runs nothing. The gate's own tests run first
test:
	$(if $(mac),,$(error want the Mac by its ssh host: make test mac=<host>, or make test all=1 mac=<host>))
	gate test $(if $(all),--all) "$(mac)"

# rewrites the layout of the Swift and the Kotlin written by hand
format:
	gate format
