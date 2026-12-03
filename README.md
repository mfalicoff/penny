# Penny

A self-hosted expense tracker for iPhone, iPad and the web. Track spending, income and investment contributions, split bills with a household or a trip, and keep your data on your own server. No bank connection.

![Penny's Insights page in the web app, with a flow diagram from income to categories and money left over, next to the iPhone home screen showing what's left to spend this month.](docs/screenshots/web-and-iphone.webp)

<p align="center"><img src="docs/screenshots/iphone.webp" width="560" alt="Penny on iPhone: the home screen with recent entries, and adding a 74.40 dinner expense."></p>

## Getting started

Penny ships as two published images, `ghcr.io/mfalicoff/penny-api` and `ghcr.io/mfalicoff/penny-web`, with PostgreSQL bundled. Put [`deploy/compose.yaml`](deploy/compose.yaml) and a `.env` made from [`deploy/.env.example`](deploy/.env.example) in one directory on your server, fill in the public origin and the two secrets, run `docker compose up -d --wait`, and put a TLS reverse proxy in front. [Self-hosting](docs/self-hosting/deployment.md) has the details, upgrades and backups; on NixOS, use the [flake module](docs/self-hosting/nixos.md).

- [Documentation](docs/README.md)
- [Local development](docs/development/setup.md)
- [License](LICENSE)

<sub>Screens use the apps' demo mode with made-up sample data.</sub>
