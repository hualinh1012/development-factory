# development-factory

A generic AI software factory: independent steps that take a ticket from the tracker to a verified release, using any coding agent, for any number of products.

- Agents start at [AGENTS.md](AGENTS.md).
- People start at [docs/](docs/README.md); the target design is in [docs/architecture/](docs/architecture/README.md).
- Build a product tree: `bin/bootstrap.sh <workspace-git-url>`. Start an agent in it: `bin/factory-run --agent <claude|codex> <product>[/<repo>]`.
- Tests: `bash tests/run.sh`.

Development factory made by Linh Hua.
