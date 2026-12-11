SHELL := bash
SCRIPTS := bin/agent-state bin/agent-hook bin/agent-install bin/agent-pick bin/agent-new bin/tmux-agent-picker agents/agy/hook tests/*.sh tmux-agent-picker.tmux

.PHONY: help test check syntax lint reload

help: ## Show this help
	@printf 'targets:\n'
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) \
		| awk -F':.*## ' '{ printf "  %-10s %s\n", $$1, $$2 }'

test: ## Run test groups in parallel, or TEST="picker hooks" for selected groups
	bash tests/run.sh $(TEST)

check: syntax lint ## Parse-check scripts and run shellcheck when installed

syntax: ## Parse-check shell scripts with bash -n
	bash -n $(SCRIPTS)

lint: ## Lint shell scripts with shellcheck when installed
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck $(SCRIPTS); \
	else \
		printf 'shellcheck not installed, skipping\n'; \
	fi

reload: ## Source ~/.tmux.conf into the running tmux server
	tmux source-file ~/.tmux.conf
