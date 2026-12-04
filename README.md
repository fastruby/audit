# Audit

Audit is a Rails application that allows users to check for vulnerabilities in their Gemfiles in an efficient and secure manner.

You can see it working in https://audit.fastruby.io

## Requirements

- Ruby version `4.0.10` (see `.ruby-version` / `.tool-versions`)
- Node version `24.18.0` (see `.tool-versions`)
- Docker + Docker Compose (recommended for local development)

## Getting started (Docker)

First, run:

```bash
bin/docker/setup && \
BUNDLE_GEMFILE=Gemfile.next bin/docker/setup
```

This will build both sets of images for each version of Rails. Then, to start the containers:

```bash
# For the current version of Rails
bin/docker/start

# For the next version of Rails
BUNDLE_GEMFILE=Gemfile.next bin/docker/start
```

Note that the web_next service starts on port 3001 and not 3000.

## Getting started (without Docker)

    ./bin/setup
    rails server

You should be able to go to http://localhost:3000 and see the landing page.

## Running tests

Inside Docker:

    bin/docker/run bin/rails test

Without Docker:

    rails test

Also run before opening a PR:

    bundle exec rubocop
    bundle exec reek

## JSON API

You can upload a `Gemfile.lock` and get the bundler-audit report back as JSON. Every JSON request needs an `X-API-Key` header matching a key in the `api_keys` table. Otherwise it gets a `401`.

The table only stores a name and a SHA-256 digest of each key, so you can only see a key right when you create it. Give it a name and the key is generated for you:

```ruby
ApiKey.create!(name: "Acme").value
```

Copy it then. If it's lost, create a new key and delete the old row.

Upload a lockfile (returns `201` with the report, or `422` with `errors`):

```bash
curl -F "gemfile[file]=@Gemfile.lock" \
     -H "X-API-Key: <your-api-key>" \
     https://audit.fastruby.io/gemfiles.json
```

Fetch an existing report:

```bash
curl -H "X-API-Key: <your-api-key>" https://audit.fastruby.io/gemfiles/ABCD1234.json
```

Both return:

```json
{
  "id": "ABCD1234",
  "vulnerabilities_count": 1,
  "warnings": [],
  "advisories": [
    {
      "label": "rack@2.0.1",
      "name": "rack",
      "version": "2.0.1",
      "id": "CVE-2024-47887",
      "cve_id": "CVE-2024-47887",
      "ghsa_id": "GHSA-vfg9-r3fq-jvx4",
      "url": "https://...",
      "title": "...",
      "description": "...",
      "criticality": "medium",
      "cvss_v2": null,
      "cvss_v3": 6.6,
      "date": "2024-10-15",
      "patched_versions": ["~> 7.1.4, >= 7.1.4.1", ">= 7.2.1.1"],
      "unaffected_versions": []
    }
  ],
  "advisory_database": {
    "commit_id": "0123456789abcdef0123456789abcdef01234567",
    "committed_at": "2026-12-01T10:00:00-05:00"
  }
}
```

`id` is the advisory's file name in [ruby-advisory-db](https://github.com/rubysec/ruby-advisory-db), usually its CVE or GHSA id; `cve_id` and `ghsa_id` are `null` when the advisory doesn't have one. `criticality` comes from the CVSS score (`none`, `low`, `medium`, `high` or `critical`), and is `null` without one.

`advisory_database` is the ruby-advisory-db commit the report was checked against (`null` if the database is missing). When it changes, a lockfile that was clean before may not be anymore. Each process updates the database at boot, and again before a scan once the last update is an hour old.

## Dual-boot Rails upgrades

This app uses the [`next_rails`](https://github.com/fastruby/next_rails) dual-boot pattern to upgrade Rails one minor version at a time. `Gemfile.next` is a symlink to `Gemfile`; the `if next?` check in `Gemfile` switches the Rails constraint when Bundler is invoked with `BUNDLE_GEMFILE=Gemfile.next` (e.g. `web_next` above, or CI).

The Rails 8.1 upgrade is complete, so both boots currently target the same version (`>= 8.1.0, < 8.2.0`) and the `if next?` branches are identical. The scaffold is deliberately kept intact so the next hop only needs to bump the `next?` branch to the newer constraint, verify it under `web_next`/CI, then flip the default over in a "make it the default" commit. Check `git log --grep="the default"` for examples of that pattern in this repo's history.

## Deploying / production notes

The app runs on Heroku (`bundler-audit-production`, stack `heroku-26`). Two things worth knowing if you're touching deploy config:

- **`Aptfile` + the `heroku-community/apt` buildpack are required.** `heroku-26`'s runtime image does not ship `git` at all (only the build image does). This app needs `git` at *runtime* because `config/initializers/bundler_audit.rb` (via `lib/bundler_audit_database_preparer.rb`) shells out to `git clone`/`git pull` to keep the local `ruby-advisory-db` checkout (used by `bundler-audit` to scan uploaded `Gemfile.lock`s) up to date on every boot. Without the apt buildpack vendoring `git` into the slug, that clone silently fails and every audit request 500s with `ArgumentError ("... is not a directory")`. The buildpack must be ordered *before* `heroku/ruby` (`heroku buildpacks:add --index 1 heroku-community/apt`) so `git` is available for the whole build+runtime lifecycle.
- If `BundlerAuditDatabasePreparer` logs `[bundler-audit] Could not prepare ruby-advisory-db ...`, that's the underlying `git` failure surfacing — check `heroku logs` for the full error rather than just the generic 500.

## Contributing

  Bug reports and pull requests are welcome on GitHub at [https://github.com/fastruby/audit](https://github.com/fastruby/audit). This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [Contributor Covenant](http://contributor-covenant.org) code of conduct.


  When Submitting a Pull Request:

  * If your PR closes any open GitHub issues, please include `Closes #XXXX` in your comment

  * Please include a summary of the change and which issue is fixed or which feature is introduced.

  * If changes to the behavior are made, clearly describe what changes.

  * If changes to the UI are made, please include screenshots of the before and after.

## License

  The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

  ## Code of Conduct

  Everyone interacting in the Audit project’s codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](../blob/main/CODE_OF_CONDUCT.md).

  ## Sponsorship

![FastRuby.io | Rails Upgrade Services](app/assets/images/fastruby-logo.png)


`Audit` is maintained and funded by [FastRuby.io](https://fastruby.io). The names and logos for FastRuby.io are trademarks of The Lean Software Boutique LLC.
