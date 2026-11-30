# Tests

End-to-end tests: the plugin gets published to a throw-away local registry and invoked exactly like ArgoCD does it.

```shell
> tests/run.sh             # run everything
> tests/run.sh tags        # only cases with "tags" in their name
> UPDATE=1 tests/run.sh    # rewrite expected outputs (review the diff!)
```

You'll need `cue` (same version as `language.version` in `src/cue.mod/module.cue`) and access to `registry.cue.works`.

## Layout

- `fixtures/` – plays the Application's source directory; each sub-directory is a CUE package.
- `cases/<name>/` – one test case each.

## Adding a case

Create `cases/<name>/` with:

| File             | Required | What it does                                                       |
|------------------|----------|--------------------------------------------------------------------|
| `params.json`    | ✅       | becomes `ARGOCD_APP_PARAMETERS`                                    |
| `expected`       | ✅ *     | expected stdout (generate it with `UPDATE=1`)                      |
| `expected-error` | ✅ *     | a string stderr must contain; the command must fail                |
| `source`         |          | sub-directory of `fixtures/` to run in (default: `fixtures/` root); `../../examples/<name>` tests an example |
| `env`            |          | extra `KEY=VALUE` lines, e.g. `ARGOCD_ENV_DEBUG=true`              |
| `command`        |          | workflow to run (default: `generate`)                              |

\* one of the two.

## What CI checks

`.github/workflows/test.yml` runs on pushes and PRs to `main`:

- `shellcheck` on the runner
- `cue fmt --check` and `cue vet`
- `plugin.yaml` matches `src/config/configMap.cue`
- both repo-server patches render
- the end-to-end tests above
