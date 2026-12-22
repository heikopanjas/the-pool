# Project Instructions for AI Coding Agents

**Last updated:** 2026-12-22

<!-- {preamble} -->

<!-- {fragment preamble.md} -->
# ⚠️ Before You Start

Run `/init-session` at the beginning of each new session, OR read this entire file before proceeding.

**DO NOT** make code changes or commits until you have done one of the above.
<!-- {/fragment} -->

<!-- {mission} -->

<!-- {fragment mission-statement.md} -->
## Mission Statement

**the-pool** runs independent C++ tasks on a fixed set of worker threads.
Each `ThreadPool` owns a FIFO queue. Callers use `Enqueue` for a future,
`TryEnqueue` for an admission decision, and `WaitForAllTasks` to wait for
an idle pool. On destruction, workers drain accepted work before the owner joins them.
<!-- {/fragment} -->

<!-- {fragment technology-stack.md} -->
## Technology Stack

- **Language:** C++26 for the library and its consumers
- **Production dependencies:** C++ standard library and platform threads (`Threads::Threads`) only
- **Build and packaging:** CMake 3.30+, Ninja, Bash (`build.sh`), PowerShell (`build.ps1`) and CPack. The project version lives in `CMakeLists.txt`.
- **Dependency management:** CMake finds GoogleTest 1.12+ or fetches the checksum-pinned 1.15.2 archive for tests. Keep test dependencies out of embedded builds.
- **Version Control:** Git
- **License:** [MIT](LICENSE)
<!-- {/fragment} -->

## Session Protocol

When starting a new session, read this entire file and confirm you have
understood the project instructions before proceeding. Summarize the project
purpose and key conventions briefly. Do not make changes until you have
confirmed your understanding.

<!-- {principles} -->

<!-- {fragment core-principles.md} -->
## Primary Instructions

- Avoid making assumptions. If you need additional context to accurately answer the user, ask the user for the missing information. Be specific about which context you need.
- Always provide the name of the file in your response so the user knows where the code goes.
- Always break code up into modules and components so that it can be easily reused across the project.
- All code you write MUST be fully optimized. ‘Fully optimized’ includes maximizing algorithmic big-O efficiency for memory and runtime, following proper style conventions for the code, language (e.g. maximizing code reuse (DRY)), and no extra code beyond what is absolutely necessary to solve the problem the user provides (i.e. no technical debt). If the code is not fully optimized, you will be fined $100.

### Working Together

Use `AGENTS.md` as the single source of project instructions. Shared skills live in `.agents/skills/`.

When initializing a session or analyzing the workspace, refer to instruction files in this order:

1. `AGENTS.md` (this file - primary instructions and single source of truth)
2. Agent-specific reference file (if present - points back to AGENTS.md)

### Update Protocol (CRITICAL)

**PROACTIVELY update this file (`AGENTS.md`) as we work together.** Whenever you make a decision, choose a technology, establish a convention, or define a standard, you MUST update AGENTS.md immediately in the same response.

**Update ONLY this file (`AGENTS.md`)** when coding standards, conventions, or project decisions evolve. Do not modify agent-specific reference files unless the reference mechanism itself needs changes.

**When to update** (do this automatically, without being asked):

- Technology choices (build tools, languages, frameworks)
- Directory structure decisions
- Coding conventions and style guidelines
- Architecture decisions
- Naming conventions
- Build/test/deployment procedures

**How to update AGENTS.md:**

- Maintain the "Last updated" timestamp at the top
- Add content to the relevant section (Project Overview, Coding Standards, etc.)
- Log every change in the "Recent Updates & Decisions" log in `UPDATES.md` with:
  - Date (with time if multiple updates per day)
  - Brief description
  - Reasoning for the change
- New log entries go directly below the changelog marker in `UPDATES.md`, newest first; load the `recent-updates` skill for the full rules
- Preserve the AGENTS.md structure: title header → timestamp → main instructions
<!-- {/fragment} -->

<!-- {fragment best-practices.md} -->
## Best Practices

### When Updating This Repository

1. **Maintain Consistency**: Keep code style consistent across the codebase
2. **Test First**: Write tests before implementing features when applicable
3. **Document Changes**: Update documentation when changing functionality
4. **Code Review**: Check admission, task exceptions, wakeups and shutdown against the [software specification](docs/software-specification.md). Verify affected tests and consumer compatibility.
5. **Date Changes**: Update the "Last updated" timestamp in this file when making changes
6. **Log Updates**: Add entries to the "Recent Updates & Decisions" log in `UPDATES.md`

### Development Guidelines

Keep the public class, shared state and submission templates in `ThreadPool.h` at
the repository root. Keep worker logic, completion tracking and shutdown in
`ThreadPool.cpp`. Preserve the global, non-copyable, non-movable `ThreadPool` class.

- Count only pending tasks toward `maxQueueSize` (default 10,000). On a full queue,
  `Enqueue` waits for space or a stop signal with a 100 ms timeout. If still running,
  it inserts even after timeout. If stopping, it throws `std::runtime_error`.
  `TryEnqueue` returns `false` on full or stopped queues before binding arguments.
  It can wait for the mutex.
- Preserve `std::packaged_task` exception handling. `Enqueue` reports task failures
  through the future. `TryEnqueue` reports only acceptance. Workers must record
  completion and remain available even when a task throws.
- Under `queueMutex_`, move the oldest task out of the queue and increment
  `activeTasks_` in one critical section. Signal `queueNotFull_` on dequeue and
  run the task outside the lock. FIFO applies to dequeue order only.
- Use `std::unique_lock` and `BindPredicate` for waits, and `std::lock_guard` for
  scoped updates. Protect changes to `stop_` and `activeTasks_` with the queue mutex
  even though both are atomic. Wake all `finished_` waiters when pending and active
  counts both reach zero.
- On shutdown, set `stop_` under the mutex, wake workers (`condition_`) and producers
  (`queueNotFull_`), and join every worker. Workers exit only once the queue is empty.

### Security & Safety

- Never include API keys, tokens, or credentials in code
- Always require explicit human confirmation before commits
- Maintain conventional commit message standards
- Keep change history transparent through commit messages
- Finish all API calls before destruction. Keep referenced data alive until tasks finish.
- Use at least one worker for progress. A worker must never call `WaitForAllTasks()`
  on its own pool or destroy it. Avoid blocking every worker on futures from the same pool.
- Coordinate producers before waiting for a complete batch. Tasks must synchronize
  their own access to shared data.

### Testing

Follow [docs/testing.md](docs/testing.md) for commands, offline GoogleTest setup
and report locations. Standalone tests are opt-in. Pass `test` for Debug or
`test release` for Release to the platform wrapper, or configure with `-DBUILD_TESTING=ON`.

- **Unit and stress tests** in [tests/ThreadPoolTests.cpp](tests/ThreadPoolTests.cpp)
  use GoogleTest and CTest. Coordinate workers with promises instead of sleeps.
  Keep the 60-second timeout per case. Cover saturation, exceptions, wakeups,
  shutdown, zero sizes and exactly-once execution under concurrent submission.
- **Integration tests** use [tests/InstallTest.cmake](tests/InstallTest.cmake)
  in ordinary builds to install into an isolated prefix and run the [consumer](tests/consumer/main.cpp).
  Verify that `find_package(ThreadPool)` supplies C++26 through `ThreadPool::threadpool`.
- **Coverage** requires a separate static Clang build with `-DTHREADPOOL_COVERAGE=ON`.
  Run the `coverage` target explicitly. CTest alone skips this check. Require exactly
  **100% of lines, branches, regions and functions per production file**. Register
  every production source and header on the `threadpool` target.
- **Sanitizers** run in separate build trees with `THREADPOOL_SANITIZER` set to
  `address,undefined` for ASan and UBSan, and `thread` for TSan.
- **Benchmark** results from `threadpool_benchmark` report
  throughput for comparison on the same machine. There is no pass threshold.

### Documentation

- Keep [docs/software-specification.md](docs/software-specification.md) in sync with
  observable behavior, errors, concurrency guarantees and boundary cases.
- Update [docs/software-description.md](docs/software-description.md) and [README.md](README.md)
  when usage, build requirements, installation or packaging changes. Verify examples
  against the public API. Update [docs/testing.md](docs/testing.md) when checks change.
- Explain synchronization and lifetime decisions in `//` comments. Document public
  APIs in `ThreadPool.h` with `///` Doxygen comments, including `\throws` for exceptions
  and `\note` for thread safety and lifetime constraints.
- Changelog: maintained in `UPDATES.md` (see the `recent-updates` skill)
<!-- {/fragment} -->

<!-- {languages} -->

## Building and Packaging

<!-- {fragment cmake-skills-hint.md} -->
Load the `cmake-build-commands` skill when building or running the project.
<!-- {/fragment} -->
Use [build.sh](build.sh) on Linux and macOS and [build.ps1](build.ps1) on Windows.
Keep options, managed directories and cleanup safeguards consistent. Both default
to static Debug and Ninja's automatic parallelism. Use `-j N` to override the job count.

- Windows builds use Microsoft `cl.exe` for both C++ and GoogleTest's C compiler.
  CI tests static and shared Release builds and packages only the static build.
- `./build.sh release --shared` builds a shared Release library. Match configuration
  and linkage when using `clean` or `rebuild`. The wrapper uses
  `build/{debug,release}-{static,shared}`. `./build.sh cleanall` removes only
  those four directories. Preserve other build trees.
- Keep `ThreadPool::threadpool` and its C++26 requirement available through
  installation, `FetchContent` and `add_subdirectory`. Use public `cxx_std_26`
  where available and verify MSVC's `/std:c++latest` mode when CMake lacks that mapping.
  The generated `ThreadPoolVersion.h` declares a namespace that conflicts with the class in
  `ThreadPool.h`. Include them in separate translation units.
- [Build](.github/workflows/build.yml) runs on pushes and pull requests for
  `main`, `develop` and `feature/**`. Require [quality checks](.github/workflows/quality.yml)
  and CTest on each platform before packaging. Use `package` for binaries and
  `package_source` once on Linux GCC. Keep both Linux compiler names in asset filenames.
- Only successful branch pushes call [Release](.github/workflows/release.yml).
  Publish the existing artifacts at the tested SHA. Derive the version from the
  CPack source archive and never move a published tag. Each new stable release
  on `main` needs a fresh CMake version. Keep every stable release.
- Keep the latest five automated prereleases on `develop` and one per exact
  `feature/**` branch, ordered by workflow run number. Remove expired prereleases
  and their tags only after successful publication. Run
  `python3 -B .github/scripts/test_release.py` for offline policy checks.

<!-- {fragment c++-skills-hint.md} -->
## C++ Coding Standards

Load the `cpp-coding-conventions` skill before writing, reviewing, or refactoring C++ code.
<!-- {/fragment} -->
The C++26 requirement, CMake minimum and root-level file layout above take
precedence over the skill's generic defaults. Preserve equivalent fallbacks
for partial C++26 support in predicate binding and deleted-function diagnostics.
Run `clang-format` on changed C++ files using [.clang-format](.clang-format)
before committing.

<!-- {integration} -->

<!-- {fragment github-workflow-summary.md} -->
## GitHub Workflow

Load the `github-workflow` skill before any GitHub interaction or when setting
up or reviewing GitHub Actions builds and releases. Use the GitHub CLI (`gh`)
exclusively for GitHub operations, including `gh api` when needed. Use Git
for local repository work. Derive checks, build steps and release files
from each project's own requirements.
<!-- {/fragment} -->

<!-- {fragment git-workflow-summary.md} -->
## Commit Protocol

- **NEVER commit automatically** — always wait for explicit user confirmation
- Stage changes, write a conventional commits message (max 50-char subject, 72-char body lines), then commit
- Load the `git-workflow` skill for the full message format, character limits, and examples before committing
- Never add co-authorship trailers or any attribution naming an AI coding agent to commit messages
<!-- {/fragment} -->

<!-- {fragment recent-updates-summary.md} -->
## Recent Updates & Decisions

Project decisions and notable changes are logged in `UPDATES.md`, below its changelog marker. The log is append-only: add new entries at the top, never edit or delete existing ones, and keep the "Last updated" timestamp in `AGENTS.md` in sync. Load the `recent-updates` skill for the entry format and full rules.
<!-- {/fragment} -->

<!-- {fragment semantic-versioning-summary.md} -->
## Semantic Versioning

Automatically bump the project version after every code change and include it in the same commit. Load the `semantic-versioning` skill for the full PATCH/MINOR/MAJOR decision rules.
<!-- {/fragment} -->
