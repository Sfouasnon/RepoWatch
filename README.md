# RepoWatch

RepoWatch is a native macOS dashboard for observing local Git repositories and the systems they deploy to. Scans never change checked-out files, but may fetch Git metadata (updating remote-tracking refs and Git's internal files). They never pull, merge, deploy, or change a database.

The dashboard also exposes guarded Git actions. Each action opens a preview dialog before it can run, and RepoWatch rechecks repository preconditions immediately before execution.

## Stoplights

- **Green — Updated:** the local branch matches its upstream, the worktree is clean, and every enabled integration that was detected is healthy.
- **Yellow — Needs review:** modified or untracked files, commits pending in either direction, a stale Vercel production deployment, or a detected integration that cannot yet be checked.
- **Red — Needs attention:** divergent Git history, an invalid repository/remote, a failed production deployment, or Supabase migrations that exist remotely but not locally.
- **Gray — Not checked:** RepoWatch has not gathered enough evidence. Unknown is never reported as green.

## Built-in help

Choose **Help → RepoWatch Help** or click the question-mark button in the toolbar for the visual workflow guide. It includes Git Locks, Status, Add/staging, Commit, Branch, Update, Push, Pull Request, Merge, Squash Merge, Fetch, and secure GitHub authentication.

## Checks

### Deterministic recommendations

RepoWatch turns recognized repository states into explicit next-step cards without sending source code to an LLM. It can detect a Git repository nested one or two levels below an incorrectly selected folder, cluster repeated Vite timestamp files into a safe `.gitignore` pattern, and flag changed dependency lockfiles for review. Replacing a monitored folder changes only RepoWatch's saved path; ignore rules still open the complete `.gitignore` preview; lockfile recommendations open read-only Git Status.

### GitHub cloud inventory

The cloud button scans repositories accessible as owner, collaborator, or organization member, including repositories that have no local checkout. RepoWatch distinguishes monitored repositories, GitHub-only repositories, empty repositories, forks, private repositories, and archived repositories. Scanning never clones or changes a repository.

GitHub-only repositories can be cloned after choosing a parent folder and confirming the exact destination. RepoWatch refuses to overwrite an existing folder and adds a successful clone to the local dashboard automatically.

For a local folder that is not connected to GitHub, create an **empty** repository on GitHub first (no README, license, or `.gitignore`). In the local project view, choose **Connect GitHub** and select the repository — the dialog lists every connectable repository (empty ones first) and verifies directly against GitHub that the selected one is still empty before allowing the connection, so a stale inventory scan can never hide a newly created repository. RepoWatch initializes Git when needed and adds `origin`; it does not stage, commit, or upload any file during connection. A GitHub repository that already contains history must be cloned instead. The dialog also shows the GitHub CLI sign-in state and offers the same secure browser sign-in as the cloud inventory window.

### Git and GitHub

RepoWatch runs `git fetch --no-tags origin`, reads the worktree without modifying it, and compares `HEAD` with the configured upstream. It does not pull or merge.

### Vercel

When `.vercel/project.json` exists, RepoWatch uses the authenticated Vercel CLI to read the latest production deployment. If Vercel provides `githubCommitSha`, it compares that SHA with the fetched GitHub upstream SHA.

### Supabase

When a `supabase` project is detected, RepoWatch uses `supabase migration list --linked`. Local-only migrations are yellow; remote-only migrations are red. RepoWatch never runs `db push`, `db reset`, `migration repair`, or any other database mutation.

Credentials remain in the official CLIs' credential stores. RepoWatch shows the authenticated username, scopes, and per-repository access level, and can configure Git to use GitHub CLI credentials. GitHub no longer accepts account passwords for Git operations, so RepoWatch uses GitHub CLI's secure browser flow and never collects or persists a password or token.

RepoWatch also reports current-branch pull requests, draft/review state, merge conflicts, CI checks, and detected GitHub branch protection.

## Guarded Git actions

- **Status:** read-only branch, file, full textual diff, and statistics (large output is bounded).
- **Git Locks:** reports exact lock ownership, age, and visible process activity. Only selected, unchanged, inactive locks older than five minutes are eligible for removal. Locks owned by another macOS user may require that user or an administrator; RepoWatch never kills their process.
- **Git Ignore:** suggests rules based on detected project files and provides a multi-select file/folder picker, full-file editor, and exact change preview. Picked items become escaped, repository-relative rules. It modifies only `.gitignore`, refuses outside-project, stale, or symbolic-link targets, and never deletes, untracks, stages, commits, or pushes.
- **Add:** stages only files explicitly selected in the dialog and warns about possible secrets and large files.
- **Commit:** verifies Git identity, shows staged changes, warns about configured hooks/filters, and refuses if file content or staging changes after preview.
- **Update Branch:** fetches and applies only a clean fast-forward. It never rebases, creates a merge commit, or rewrites history. Untracked files never block an update; Git itself refuses a fast-forward that would overwrite one.
- **Sync All / auto-sync:** the toolbar's Sync All button — and, when the "Auto-sync after scans" setting is on, every completed scan — makes one safe sweep in both directions through the same guarded pipelines as the manual actions, one repository at a time. Pull direction: a repository that opts in (per-repository setting), has an upstream, is strictly behind (zero commits ahead), and has no modified or staged files is fast-forwarded. Push direction: committed work that is strictly ahead of its upstream — or on a branch with an origin that was never pushed (the upstream is created) — is published without force; protected branches are only ever explained or, for a verified-empty repository, bootstrapped once. Every action re-verifies fetch, cleanliness, locks, unfinished operations, HEAD, state fingerprint, and the remote SHA immediately before executing. Staging, committing, merging, rebasing, and force pushes never run automatically, and the report lists any work that exists only in uncommitted files.
- **Push:** fetches first, prohibits force pushes, checks GitHub again, and blocks direct pushes to `main`, `master`, and `release/*`. The only exception is a one-time initial push when the entire GitHub repository is verified empty immediately before publishing.
- **Branch:** creates or switches branches only with a clean working tree.
- **Merge:** shows incoming commits and file statistics, tests for conflicts, creates a local `repowatch/safety/...` branch, and aborts a failed merge.
- **Squash:** uses squash-merge semantics to create one local commit after the same preview and safety checks.
- **Pull request:** requires a fully pushed branch and creates a draft PR through the authenticated GitHub CLI.

All Git work for a repository is serialized within RepoWatch. Before an action runs, RepoWatch rechecks HEAD plus a fingerprint of the index, worktree, and unfinished-operation state. It detects merge, rebase, cherry-pick, revert, and bisect state; shallow and sparse clones; linked worktrees; submodules; Git LFS; Git hooks; and custom filters. Commands support cancellation, bounded output, and concurrent pipe draining.

Health history is retained per repository, optional native notifications report worsening health, local projects can be searched or bulk-added, and persistence maintains a recovery backup.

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
- Access cannot be manufactured by credentials: repository owners and organization policies still determine read, write, maintain, and admin permissions. RepoWatch displays the permission GitHub reports.
