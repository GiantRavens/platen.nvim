test:   ## Tier 1: specs, help tags, lint (seconds)
	PLATEN_TEST_TIERS=1 ci/test.sh

smoke:  ## both tiers: Tier 1, then a stranger's install from the README snippet
	ci/test.sh

lint:
	luacheck lua plugin tests ci

hooks:  ## turn on the pre-commit and pre-push hooks for this clone
	ci/install-hooks.sh

.PHONY: test smoke lint hooks
