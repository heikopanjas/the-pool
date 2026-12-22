# Recent Updates & Decisions

This file is the append-only log of project decisions and notable changes, maintained by coding agents following the `recent-updates` skill. Everything below the marker line is user-owned history that slopctl never writes; `slopctl update` keeps the part above the marker current while it is unedited.

<!-- {changelog} -->

### 2026-12-22 (v1.2.0, 18:34 slopctl fragment repair)

- restored five fragment boundaries in `AGENTS.md` and refreshed the `UPDATES.md` header
- rationale: let slopctl recognize customized sections and track the header while preserving project guidance and history
- version unchanged at 1.2.0 because only documentation and slopctl metadata changed

### 2026-12-22 (v1.2.0, 14:24 windows builds with msvc)

- added `build.ps1` for Windows with the same build, test and cleanup options as `build.sh`
- selected Microsoft cl.exe for C and C++ and added Windows DLL and installed consumer tests to CI
- rationale: keep GoogleTest and the library on one compiler and exercise both platform wrappers
- version bump: 1.1.0 to 1.2.0 (MINOR - new Windows build command with no library API changes)

### 2026-12-22 (v1.1.0, 14:10 readme and examples)

- documented the local install, CMake integration, queue behavior and release packages
- rationale: give readers runnable examples and clarify how to bound pending work
- version unchanged because this documents the pending 1.1.0 release

### 2026-12-22 (v1.1.0, 14:03 automatic branch releases)

- publish tested packages for pushes to main, develop and feature branches
- keep all stable releases, five develop prereleases and one prerelease per feature branch
- distinguish Linux compilers and test release policy offline before packaging
- rationale: remove manual tagging and duplicate builds while preserving the tested artifacts
- version bump: 1.0.0 to 1.1.0 (MINOR - new release automation with an unchanged library API)

### 2026-12-22 (v1.0.0, 13:52 agent configuration cleanup)

- removed the Cursor session command and GitHub Copilot instructions
- rationale: keep project guidance in `AGENTS.md` and the shared skills
- version unchanged at 1.0.0 because only agent configuration changed

### 2026-12-22 (v1.0.0, 13:46 changelog migration)

- moved 11 historical entries from `docs/PREVIOUS_AGENTS.md` into `UPDATES.md`
- rationale: keep earlier project decisions alongside the current log
- version unchanged at 1.0.0 because only the location of the history changed

### 2026-12-22 (v1.0.0, thread pool agent instructions)

- filled in the project, concurrency, testing and documentation guidance in `AGENTS.md`
- restored local build, formatting and release guidance and corrected the C++ skill name
- rationale: keep the library contract and quality checks explicit where generic skills differ
- version unchanged at 1.0.0 because only agent configuration and its log changed

### 2026-12-22 - Local build script

- Added `build.sh` to build, test, clean, and rebuild with consistent CMake and Ninja settings.
- Separate Debug and Release directories for each library type keep cleanup local to the selected build.
- Enabled parallel builds by default and added `cleanall` to reset all four configurations while preserving unrelated build trees.

### 2026-12-22 - C++26 and consumer requirements

- Require CMake 3.30 and export `cxx_std_26` so installed and embedded consumers select C++26.
- Use C++26 predicate binding and deleted-function diagnostics where supported. Keep the same semantics on partial C++26 implementations.
- Updated the compiler matrix for C++26 and recorded the restriction on external production dependencies.

### 2026-12-22 - Automated tests and coverage requirements

- Added GoogleTest, CTest, sanitizer jobs, and a strict four-metric LLVM coverage check to catch regressions before packaging.
- Raised the CMake minimum to 3.20 for C++23 standard selection and documented the test workflow.

### 2025-12-07 - GitHub Actions CI/CD

- Added build workflow for develop and feature branches with multi-compiler testing
- Added release workflow for automated GitHub releases on v* tags
- Release workflow validates that tags are on main branch before proceeding
- Automated package creation for Linux, macOS, and Windows platforms

### 2025-12-07 - Build System Enhancements

- Updated documentation to use Ninja generator and generator-agnostic cmake --build commands
- Added CMake-configured version header (ThreadPoolVersion.h.in)
- Added CPack configuration for source and binary package generation
- Added file headers with copyright and license information to all source files

### 2025-12-07 - FetchContent Compatibility

- Added alias target `ThreadPool::threadpool` for FetchContent compatibility
- Consumers can now use the same target name with both `find_package()` and `FetchContent`
- This follows CMake best practices for library distribution

### 2025-10-05 (v0.1.0, initial setup)

- initial AGENTS.md setup
- established core coding standards and conventions
- defined repository structure and governance principles

### 2025-10-03 - Const Function Parameters

- Updated all function input parameters to be const
- Added convention to coding guidelines: all input parameters should be const
- Improves code safety by preventing accidental modification of parameters
- Template forwarding references (T&&) remain unchanged as they require perfect forwarding

### 2025-10-03 - Added clang-format Configuration

- Added `.clang-format` file with project-specific formatting rules
- Key settings: 4-space indentation, 160 column limit, custom brace wrapping, left pointer alignment
- Updated AGENTS.md to reference clang-format as the authoritative formatting source
- Emphasized importance of running clang-format before commits

### 2025-10-03 - Comparison Convention Terminology

- Updated terminology from "Yoda conditions" to "constant on left-hand side of equality comparisons"
- This convention prevents accidental assignment in conditionals and improves code safety

### 2025-10-03 - C++23 and CMake Integration

- Updated project to C++23 standard (from C++11/14)
- Added CMakeLists.txt with shared/static library support via BUILD_SHARED_LIBS
- Updated build commands with CMake workflow
- Documented compiler requirements (GCC 11+, Clang 13+, MSVC 2022+)

### 2025-10-03 - Initial Documentation

- Created AGENTS.md based on existing ThreadPool implementation
- Documented current C++ coding conventions observed in codebase
- Established documentation standards for future development
