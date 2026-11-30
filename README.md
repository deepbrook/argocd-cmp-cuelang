# CUE CMP for ArgoCD

Enables ArgoCD to render kubernetes manifests using `cue`.

Point it at a directory, and it runs `cue export` in there. That's it.


## Installation

You can install the CMP using the provided container image and plugin configuration

In the following section we provide snippets to apply the provided `Deployment` patch to
install `argocd-cmp-cuelang`. Please be aware that we assume that ArgoCD has been installed
into the `argocd` namespace, and the name of the ArgoCD Repo Server deployment is
`argocd-repo-server`; should this **not** be the case, you will need to update
the snippets accordingly.

We provide two separate installation patches for the side-car:

- Using the baked-in plugin.yaml from the container image
- Using a separate configMap for the plugin.yaml and mounting it into the side-car

Both patches use the `argocd-cmp-cuelang` container image by default. Customization is
of course entirely possible, but at your own risk.

Generate the patch using the baked-in plugin.yaml as follows:

```shell
> cue cmd patch github.com/deepbrook/argocd-cmp-cuelang/config@v0.0.17 > patch.yaml
```

If you'd like to use a separate configMap only requires `-t cm=true`:

```shell
> cue cmd patch github.com/deepbrook/argocd-cmp-cuelang/config@v0.0.17 -t cm=true > patch.yaml
```

Inspect and apply the patch

```
> cat patch.yaml  # Inspect the patch
> kubectl patch deployment --namespace=argocd argocd-repo-server --patch-file=patch.yaml
```

Restart the pods and you're done!

### Additional Tooling

By default, the patch provided by this module uses our own minimal image for the sidecar.
It's a minimal image with nothing besides `cue` itself installed.

Should you require additional tooling for your projects, for example if you invoke
other binaries using `tool/exec` in your `cue` workflows, you will have to provision these
yourself.

You have several options to achieve this:

1. **Use Your Own Image** (recommended)
   Building your own minimal image for your use-case is recommended, as it avoids bloated third-party images
   and minimizes security risks, as the [config management plugins are granted a level of trust](https://argo-cd.readthedocs.io/en/stable/operator-manual/config-management-plugins/#config-management-plugins) by ArgoCD.

1. **Use a Third-Party Image**
   Using an image other than `ghcr.io/deepbrook/argocd-cmp-cuelang` will make it easier for your cue workflows to install
   dependencies (if they're not already included with the image).

Regardless of your choice, make sure to set `CUE_CACHE_DIR` to an existing directory **within** the image. The plugin isn't granted write access to the working directory. Have a look at our [Containerfile](./Containerfile) to see how we solve this.

## Usage

The plugin kicks in as soon as a `.cue` file is detected in the source directory:

```yaml
spec:
  source:
    plugin:
      name: cuelang-v0.0.17
      parameters:
        - name: package-path
          string: "manifests"
```

Think of it as `cd <package-path> && cue export ...` — the plugin walks into the directory and exports the package it finds there as YAML.

### Parameters

| Parameter      | Type   | Required | Becomes                         | Default                     |
|----------------|--------|----------|---------------------------------|-----------------------------|
| `package-path` | string | ✅       | working directory of `cue`      | –                           |
| `package-name` | string |          | `.:<package-name>`              | base name of `package-path` |
| `expressions`  | array  |          | `-e <expression>` (one each)    | `[]` – the whole package    |
| `schema`       | string |          | `-d <schema>`                   | `""` – none                 |
| `tags`         | array  |          | `-t <key=value>` (one each)     | `[]`                        |
| `files`        | array  |          | positional file arguments       | `[]`                        |

A few things worth knowing:

- `package-path` is relative to the Application's `spec.source.path`.
- With `package-path: "."`, `cue` picks the directory's only package (unless you set `package-name`).
- Output is always `--out=yaml`.
- Every expression ends up as its own YAML document, separated by `---` – exactly what ArgoCD wants.
- `files` are relative to `package-path`; handy for feeding YAML/JSON data into your package.
- `tags` inject values into fields marked with `@tag(...)` in your package.

### Example

Given this layout:

```
my-app/            # spec.source.path
└── web/
    ├── web.cue    # package web
    └── values.yaml
```

…and these parameters:

```yaml
parameters:
  - name: package-path
    string: "web"
  - name: expressions
    array: ["deployment", "service"]
  - name: files
    array: ["values.yaml"]
```

…the plugin runs this inside `my-app/web/`:

```shell
> cue export .:web values.yaml -e=deployment -e=service --out=yaml
```

### Debugging

Set `DEBUG=true` in the Application's `spec.source.plugin.env` (ArgoCD exposes it as `ARGOCD_ENV_DEBUG`) and the exact command is printed as a YAML comment at the top of the output.

## Promoting with Kargo

[Kargo](https://kargo.io) has no built-in CUE step, and it doesn't need one.

Think of a restaurant: Kargo swaps the ingredients, and Argo CD (with this plugin) does the cooking.

- **Kargo** edits a plain YAML file per stage (say, an image tag) and commits it.
- **Argo CD** renders your CUE package with that file fed in through `files`.
- **CUE** validates whatever Kargo wrote against your schema, so a bad value fails the render instead of hitting the cluster.

Everything below runs on open-source Kargo.

### The layout

```
examples/kargo/            # spec.source.path
└── app/                   # package-path
    ├── app.cue            # package app – schema + manifests
    └── stages/
        ├── dev.yaml       # Kargo writes here…
        └── prod.yaml      # …and here
```

Each stage file is just data:

```yaml
stage:
  name: dev
  image:
    repository: public.ecr.aws/nginx/nginx
    tag: 1.29.0          # ← Kargo bumps this
  replicas: 1
```

### Argo CD side

One Application per stage. They all point at the same package and differ only in the file passed in:

```yaml
plugin:
  name: cuelang-v0.0.17
  parameters:
    - name: package-path
      string: app
    - name: files
      array: ["stages/dev.yaml"]
    - name: expressions
      array: ["deployment", "service"]
```

### Kargo side

The promotion is short: clone, bump, commit, push, sync.

```yaml
steps:
  - uses: git-clone
    config:
      repoURL: ${{ vars.gitopsRepo }}
      checkout:
        - branch: main
          path: ./src
  - uses: yaml-update
    as: update
    config:
      path: ./src/examples/kargo/app/stages/${{ ctx.stage }}.yaml
      updates:
        - key: stage.image.tag
          value: ${{ imageFrom(vars.imageRepo).Tag }}
  - uses: git-commit
    as: commit
    config:
      path: ./src
      message: ${{ task.outputs.update.commitMessage }}
  - uses: git-push
    config:
      path: ./src
  - uses: argocd-update
    config:
      apps:
        - name: web-${{ ctx.stage }}
          sources:
            - repoURL: ${{ vars.gitopsRepo }}
              desiredRevision: ${{ task.outputs.commit.commit }}
```

The full example lives in [`examples/kargo/`](./examples/kargo):

- [`app/`](./examples/kargo/app) – the CUE package and stage files
- [`argocd/applicationset.yaml`](./examples/kargo/argocd/applicationset.yaml) – one Application per stage
- [`kargo/kargo.yaml`](./examples/kargo/kargo/kargo.yaml) – Project, Warehouse, PromotionTask and Stages

Swap `https://github.com/example/gitops.git` for your repo, and `examples/kargo` for wherever your package lives.

### Good to know

- The rendered manifests aren't committed anywhere, so you review the *inputs* in git and the rendered *output* in Argo CD's diff view.
- Want rendered YAML in git? Add a CI job that runs `cue export` into a per-stage branch and point Argo CD there.
- Kargo only touches the key you tell it to. Anything else in the stage file (like `replicas`) is still yours to edit.
- Every Application needs the `kargo.akuity.io/authorized-stage` annotation, or Kargo isn't allowed to sync it.

---

More on CMPs: [ArgoCD config management plugins](https://argo-cd.readthedocs.io/en/stable/operator-manual/config-management-plugins/) · [`cue help export`](https://cuelang.org/docs/reference/command/cue-help-export/)

More on Kargo: [promotion steps](https://docs.kargo.io/user-guide/reference-docs/promotion-steps) · [promotion tasks](https://docs.kargo.io/user-guide/reference-docs/promotion-tasks) · [Argo CD integration](https://docs.kargo.io/user-guide/how-to-guides/argo-cd-integration)
