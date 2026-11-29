# Factory ops repo

The deployment of the factory for automation mode (see the factory's docs/architecture/D-technology-architecture.md §2.1): which products it serves, the step workflows, the secrets and the dashboard's deployment. Copy this folder into a new private repository, then:

1. Edit `products.yaml`.
2. Generate the workflows from the factory: `<factory>/bin/factory-ops-render .` (re-run after every factory upgrade).
3. Repository variables: `FACTORY_REPO` (owner/name of the factory repo), `FACTORY_APP_ID`, `FACTORY_DASHBOARD_URL`.
4. Secrets: `FACTORY_APP_PRIVATE_KEY` (the factory GitHub App), `FACTORY_SIGNING_KEY` (any long random string; signs the worker's report and verdict markers), `ANTHROPIC_API_KEY` and/or `OPENAI_API_KEY`, one `FACTORY_DASHBOARD_TOKEN_<suffix>` per product.
5. Install the GitHub App on this repo and on every product's workspace and code repos.

The App key is used only by the token step; each step job gets a one-hour installation token with that step's permissions, and agents never see the App key or the signing key.
