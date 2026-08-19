# Savvy Engineering Rules

## Product principles

* Savvy is a Personal Life Operating System.
* North Star: "Never wonder what to do next again."
* Do not fabricate application data.
* Prefer truthful empty/null/unavailable states over fake defaults.
* Do not ask users to manually manage data that the system can derive itself.
* One user action should update all affected system state consistently.

## Architecture

* Backend: FastAPI, PostgreSQL, SQLAlchemy, Alembic.
* Active backend entrypoint is `savvy/main.py`.
* Active backend domain architecture is `savvy/domain/**`.
* Never revive or extend legacy `/api/v1` routers.
* Never create a parallel architecture when a modern domain already exists.
* Flutter uses Riverpod.
* Flutter must never call an LLM provider directly.
* All AI traffic goes through the backend AI gateway.
* JWT identity is authoritative.
* Never use hard-coded user IDs or workspace IDs.
* Workspace membership and authorization must be enforced server-side.
* Preserve `workspace_id`, owner/member identity, and visibility semantics.

## Code quality

* Read the relevant existing code before modifying anything.
* Prefer minimal, architecture-consistent changes.
* Do not perform broad rewrites unless explicitly requested.
* Preserve strong typing.
* Add proper error handling.
* Do not silently swallow authorization, validation, or server failures.
* Valid empty state is not an error.
* Avoid speculative feature work.

## Flutter

* Keep backend as canonical source of truth.
* Do not duplicate business rules client-side when the backend owns them.
* Handle nullable backend fields truthfully.
* Avoid fake fallback values that change business meaning.
* Preserve current Riverpod state-management architecture.
* Avoid layout changes unrelated to the requested task.

## Testing

* Run relevant tests after implementation.
* Run `flutter analyze` for Flutter changes when available.
* Run relevant Flutter tests when available.
* Never claim a test passed if it was not executed.
* Report pre-existing failures separately from regressions caused by the task.

## Git safety

* Never run `git push` unless the user explicitly asks for it.
* Never force-push.
* Never run `git reset --hard`.
* Never run destructive `git clean` commands.
* Never delete branches without explicit user approval.
* Never rewrite Git history.
* Do not commit unless explicitly instructed.
* Always show `git status` and summarize `git diff` after implementation.

## Secrets and safety

* Never print or expose tokens, passwords, API keys, or `.env` secrets.
* Never modify secret values unless explicitly instructed.
* Do not weaken authentication, authorization, CORS, or workspace isolation for convenience.

## Workflow

For every engineering task:

1. Inspect the relevant live local code.
2. Explain the root cause briefly.
3. Propose the minimal architecture-consistent fix.
4. Implement only after the task is clear.
5. Run relevant checks/tests.
6. Summarize changed files, test results, remaining risks, and git status.
7. Stop before commit/push unless explicitly authorized.
