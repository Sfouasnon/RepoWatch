# RepoWatch

RepoWatch is a native macOS dashboard for observing local Git repositories and the systems they deploy to. Scanning is read-only: it fetches Git remote metadata and runs health checks without pulling, merging, deploying, or changing a database.

The dashboard also exposes guarded Git actions. Each action opens a preview dialog before it can run, and RepoWatch rechecks repository preconditions immediately before execution.

## Stoplights

- **Green — Updated:** the local branch matches its upstream, the worktree is clean, and every enabled integration that was detected is healthy.
- **Yellow — Needs review:** modified or untracked files, commits pending in either direction, a stale Vercel production deployment, or a detected integration that cannot yet be checked.
- **Red — Needs attention:** divergent Git history, an invalid repository/remote, a failed production deployment, or Supabase migrations that exist remotely but not locally.
- **Gray — Not checked:** RepoWatch has not gathered enough evidence. Unknown is never reported as green.

## Built-in help

Choose **Help → RepoWatch Help** or click the question-mark button in the toolbar for the visual workflow guide. It defines Status, Add/staging, Commit, Branch, Push, Pull Request, Merge, Squash Merge, and Fetch; separates local actions from GitHub actions; and documents every RepoWatch safety rule.

## Checks

### Deterministic recommendations

RepoWatch turns recognized repository states into explicit next-step cards without sending source code to an LLM. It can detect a Git repository nested one or two levels below an incorrectly selected folder, cluster repeated Vite timestamp files into a safe `.gitignore` pattern, and flag changed dependency lockfiles for review. Replacing a monitored folder changes only RepoWatch's saved path; ignore rules still open the complete `.gitignore` preview; lockfile recommendations open read-only Git Status.

### GitHub cloud inventory

The cloud button scans every repository owned by the authenticated GitHub account, including repositories that have no local checkout. RepoWatch distinguishes monitored repositories, GitHub-only repositories, empty repositories, forks, private repositories, and archived repositories. Scanning never clones or changes a repository.

GitHub-only repositories can be cloned after choosing a parent folder and confirming the exact destination. RepoWatch refuses to overwrite an existing folder and adds a successful clone to the local dashboard automatically.

For a local folder that is not connected to GitHub, create an **empty** repository on GitHub first (no README, license, or `.gitignore`). In the local project view, choose **Connect GitHub**, select that empty repository, and confirm the preview. RepoWatch initializes Git when needed and adds `origin`; it does not stage, commit, or upload any file during connection. A GitHub repository that already contains history must be cloned instead.

### Git and GitHub

RepoWatch runs `git fetch --no-tags origin`, reads the worktree without modifying it, and compares `HEAD` with the configured upstream. It does not pull or merge.

### Vercel

When `.vercel/project.json` exists, RepoWatch uses the authenticated Vercel CLI to read the latest production deployment. If Vercel provides `githubCommitSha`, it compares that SHA with the fetched GitHub upstream SHA.

### Supabase

When a `supabase` project is detected, RepoWatch uses `supabase migration list --linked`. Local-only migrations are yellow; remote-only migrations are red. RepoWatch never runs `db push`, `db reset`, `migration repair`, or any other database mutation.

Credentials remain in the official CLIs' credential stores. RepoWatch does not collect or persist tokens.

## Guarded Git actions

- **Status:** read-only branch, file, and diff summary.
- **Git Ignore:** suggests rules based on detected project files and provides a multi-select file/folder picker, full-file editor, and exact change preview. Picked items become escaped, repository-relative rules. It modifies only `.gitignore`, refuses outside-project, stale, or symbolic-link targets, and never deletes, untracks, stages, commits, or pushes.
- **Add:** stages only files explicitly selected in the dialog.
- **Commit:** shows the staged file set and diff statistics; refuses if staging changes after preview.
- **Push:** fetches first, prohibits force pushes, checks GitHub again, and blocks direct pushes to `main`, `master`, and `release/*`. The only exception is a one-time initial push when the entire GitHub repository is verified empty immediately before publishing.
- **Branch:** creates or switches branches only with a clean working tree.
- **Merge:** shows incoming commits and file statistics, tests for conflicts, creates a local `repowatch/safety/...` branch, and aborts a failed merge.
- **Squash:** uses squash-merge semantics to create one local commit after the same preview and safety checks.
- **Pull request:** requires a fully pushed branch and creates a draft PR through the authenticated GitHub CLI.

Pushing a topic branch does not change `main`. The normal publication flow is **Branch → Add → Commit → Push → Draft PR → Merge after review**. Creating a new branch is allowed with local changes and safely carries those changes onto the new branch; switching to an existing branch still requires a clean working tree.

For a brand-new connection, the bootstrap flow is **Connect GitHub → Add → Commit → Initial Push**. That first push establishes `main` in the empty repository. Future work returns to the protected topic-branch and pull-request flow.

Merge, squash, commit, and branch actions remain local until Push is separately previewed and confirmed. RepoWatch does not provide force push, history rewrite, branch deletion, remote deletion, database deployment, or production deployment actions.

## Build and run

The project builds with Swift 6.1 and macOS 14 or newer. Full Xcode is not required for command-line builds.

```sh
swift run RepoWatch
```

To assemble a local ad-hoc-signed app bundle:

```sh
chmod +x scripts/build_app.sh
./scripts/build_app.sh release
open dist/RepoWatch.app
```

The project includes a complete macOS icon set. To regenerate `AppIcon.icns` after replacing the 1024px source artwork:

```sh
chmod +x scripts/generate_iconset.sh
./scripts/generate_iconset.sh
```

Repository configuration and the most recent snapshots are stored at:

```text
~/Library/Application Support/RepoWatch/state.json
```

Removing a project from RepoWatch only removes it from this file; it never deletes the local project.

## Current boundaries

- Automatic scans run while RepoWatch remains open, including from its menu-bar item.
- Vercel requires a linked project and an authenticated `vercel` CLI.
- Supabase requires an installed, authenticated CLI and a linked project.
- GitHub access depends on authenticated `gh` and Git credentials. RepoWatch stores no GitHub token.
