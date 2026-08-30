import SwiftUI

struct RepoWatchHelpView: View {
    private let topics: [HelpTopic] = [
        HelpTopic(title: "Recommendations", symbol: "lightbulb.max", scope: "Deterministic guidance", explanation: "Recognizes specific, testable states such as a Git repository nested inside the monitored folder, repeated generated Vite files, or a changed dependency lockfile. Recommendations use local rules—not an LLM—and never run without your confirmation."),
        HelpTopic(title: "Sync All", symbol: "arrow.triangle.2.circlepath", scope: "Safe automation", explanation: "One safe sweep in both directions: fast-forwards opted-in repositories that are strictly behind GitHub, then publishes committed work on non-protected branches without force (creating the upstream for a never-pushed branch). Runs the same guarded checks as the manual Update and Push actions, one repository at a time. With Auto-sync after scans enabled, it also runs after each completed scan. It never stages, commits, merges, rebases, or force-pushes, and it reports any work that exists only in uncommitted files."),
        HelpTopic(title: "Connect GitHub", symbol: "link.badge.plus", scope: "Local setup", explanation: "Attaches a local folder to an empty GitHub repository you created first. The dialog lists every connectable repository and verifies against GitHub that the selected one is still empty. RepoWatch may initialize Git and add origin, but it does not add files, commit, or upload during connection."),
        HelpTopic(title: "Status", symbol: "list.bullet.rectangle", scope: "Read only", explanation: "Shows the current branch, tracked changes, staged files, untracked files, and the difference from GitHub. Status never changes the repository."),
        HelpTopic(title: "Git Locks", symbol: "lock.trianglebadge.exclamationmark", scope: "Recovery", explanation: "Shows Git lock paths, macOS ownership, age, and whether a visible process has the lock open. RepoWatch only offers recovery for unchanged locks at least five minutes old and never kills another user's process."),
        HelpTopic(title: "Git Ignore", symbol: "eye.slash", scope: "Local configuration", explanation: "Suggests project-specific rules or lets you choose multiple files and folders in a native picker. Selections become exact repository-relative rules. It previews the complete .gitignore and never deletes, untracks, stages, commits, or pushes."),
        HelpTopic(title: "Add files", symbol: "plus.rectangle.on.folder", scope: "Local staging area", explanation: "Selects which changed or new files belong in the next commit. Adding a file does not commit it and does not upload it. This is also called staging."),
        HelpTopic(title: "Commit", symbol: "checkmark.seal", scope: "Local repository", explanation: "Creates a named snapshot from only the staged files. A commit remains on your Mac until you push its branch."),
        HelpTopic(title: "Branch", symbol: "arrow.triangle.branch", scope: "Local line of work", explanation: "Creates an independent line of development. Creating a new branch safely carries current local changes onto it; switching to an existing branch requires a clean working tree."),
        HelpTopic(title: "Push", symbol: "arrow.up.circle", scope: "Publishes to GitHub", explanation: "Uploads commits from the current branch. A topic branch does not change main. RepoWatch never force-pushes. It permits a one-time initial main push only when GitHub is verified empty, then protects main from future direct pushes."),
        HelpTopic(title: "Update Branch", symbol: "arrow.down.circle", scope: "Local fast-forward", explanation: "Moves a clean local branch forward to its upstream only when Git proves no merge or rebase is needed. It never creates a merge commit or rewrites history."),
        HelpTopic(title: "GitHub account", symbol: "person.badge.key", scope: "Secure authentication", explanation: "Uses GitHub CLI's browser sign-in and system credential store. GitHub account passwords are not accepted for Git operations, and RepoWatch never collects or saves a password or token."),
        HelpTopic(title: "Pull request (PR)", symbol: "arrow.triangle.pull", scope: "Proposal on GitHub", explanation: "Asks to bring a pushed topic branch into a base branch such as main. RepoWatch creates draft PRs so they can be reviewed and checked before merging."),
        HelpTopic(title: "Merge", symbol: "arrow.triangle.merge", scope: "Local repository", explanation: "Combines a selected source branch into the branch currently checked out and preserves the branch history with a merge commit. RepoWatch previews commits and files, checks for conflicts, and creates a safety branch first. It does not push the result."),
        HelpTopic(title: "Squash merge", symbol: "arrow.down.to.line.compact", scope: "Local repository", explanation: "Combines all incoming changes into one new local commit instead of preserving every source commit. This keeps main history concise but loses the individual source-branch commit boundaries. It does not push the result."),
        HelpTopic(title: "Fetch", symbol: "arrow.down.circle", scope: "Read remote information", explanation: "Downloads GitHub branch and commit metadata for comparison without changing the checked-out files. RepoWatch scans with fetch; it never performs an automatic pull or merge.")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                publishFlow
                stoplights
                glossary
                goldenRules
            }
            .padding(30)
        }
        .frame(minWidth: 850, minHeight: 650)
        .navigationTitle("RepoWatch Help")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Git and GitHub without guesswork", systemImage: "questionmark.circle.fill")
                .font(.largeTitle.weight(.bold))
            Text("RepoWatch separates inspection, local history, and GitHub publishing so you can see exactly when an action leaves your Mac.")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var publishFlow: some View {
        HelpSection(title: "Recommended publication flow", subtitle: "Each arrow is a separate, previewed decision.") {
            HStack(spacing: 6) {
                FlowStep(title: "Branch", symbol: "arrow.triangle.branch", scope: "Local")
                FlowArrow()
                FlowStep(title: "Add", symbol: "plus.rectangle.on.folder", scope: "Local")
                FlowArrow()
                FlowStep(title: "Commit", symbol: "checkmark.seal", scope: "Local")
                FlowArrow()
                FlowStep(title: "Push", symbol: "arrow.up.circle", scope: "GitHub")
                FlowArrow()
                FlowStep(title: "Draft PR", symbol: "arrow.triangle.pull", scope: "GitHub")
                FlowArrow()
                FlowStep(title: "Merge", symbol: "arrow.triangle.merge", scope: "GitHub")
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))

            Label("A pushed topic branch does not affect main until its pull request is merged.", systemImage: "info.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private var stoplights: some View {
        HelpSection(title: "Stoplights", subtitle: "Unknown information remains gray rather than being reported as healthy.") {
            HStack(spacing: 12) {
                StoplightHelpCard(status: .green, text: "Synchronized and healthy")
                StoplightHelpCard(status: .yellow, text: "Reviewable local or remote difference")
                StoplightHelpCard(status: .red, text: "Unsafe, divergent, or failed state")
                StoplightHelpCard(status: .unknown, text: "Not checked or not configured")
            }
        }
    }

    private var glossary: some View {
        HelpSection(title: "Action glossary", subtitle: "Local actions do not change GitHub until you separately push.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 350), spacing: 12)], spacing: 12) {
                ForEach(topics) { topic in
                    HelpTopicCard(topic: topic)
                }
            }
        }
    }

    private var goldenRules: some View {
        HelpSection(title: "RepoWatch safety rules", subtitle: nil) {
            VStack(alignment: .leading, spacing: 10) {
                RuleRow(text: "A scan may fetch metadata, but never pulls or changes checked-out files.")
                RuleRow(text: "Git operations for the same repository are serialized, and consequential previews are invalidated if files, staging, HEAD, or operation state changes.")
                RuleRow(text: "A lock is removed only after owner, age, activity, repository state, and unchanged-file checks; active locks are never removed.")
                RuleRow(text: "Recommendations are deterministic, explain their evidence, and require a preview or confirmation before changing anything.")
                RuleRow(text: "Connect works only with an empty GitHub repository and never stages, commits, or uploads files.")
                RuleRow(text: "Git Ignore preserves the reviewed file and refuses to overwrite a .gitignore that changed after preview.")
                RuleRow(text: "Add stages only the files you explicitly select.")
                RuleRow(text: "Possible secrets, large files, Git hooks, and custom filters are disclosed before staging or committing.")
                RuleRow(text: "Push is non-force and rechecks GitHub before publishing; the initial main push requires a still-empty remote.")
                RuleRow(text: "Merge and squash merge preview incoming commits and create a local safety branch.")
                RuleRow(text: "Draft PR creation never merges the PR automatically.")
                RuleRow(text: "Vercel and Supabase checks are observational; RepoWatch does not deploy or mutate databases.")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

private struct HelpTopic: Identifiable {
    var id: String { title }
    let title: String
    let symbol: String
    let scope: String
    let explanation: String
}

private struct HelpSection<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold))
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            content
        }
    }
}

private struct FlowStep: View {
    let title: String
    let symbol: String
    let scope: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.callout.weight(.semibold))
            Text(scope).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct FlowArrow: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.bold))
            .foregroundStyle(.tertiary)
    }
}

private struct StoplightHelpCard: View {
    let status: StoplightStatus
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(status: status, size: 13)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.label).fontWeight(.semibold)
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity)
        .background(status.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(status.color.opacity(0.16)))
    }
}

private struct HelpTopicCard: View {
    let topic: HelpTopic

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: topic.symbol)
                .font(.title3)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(topic.title).font(.headline)
                    Spacer()
                    Text(topic.scope)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }
                Text(topic.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct RuleRow: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "checkmark.shield.fill")
            .foregroundStyle(.secondary)
    }
}

struct RepoWatchHelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("RepoWatch Help") { openWindow(id: "help") }
                .keyboardShortcut("?", modifiers: .command)
        }
    }
}
