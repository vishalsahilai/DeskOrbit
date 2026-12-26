# Contributing

1. For anything larger than a small fix, open an issue first.
2. Fork, create a branch, and make your change. [docs/BUILDING.md](docs/BUILDING.md) covers setup.
3. Add or update tests, then run `make test`.
4. Open a pull request that says what changed and how you checked it.

Keep to the project's limits: public Apple APIs only, no network access, no AI features, no runtime dependencies, and no features outside the eight modules. All window changes go through `WindowService`. Scripts delete files only with `remove_generated`.

By contributing you agree that your work is released under the MIT License.
