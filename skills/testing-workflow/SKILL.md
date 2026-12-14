---
name: testing-workflow
description: The user's testing requirements and workflow - TDD, bug-repro-test-first, parameterized tests, and reusing project fixtures. Use whenever writing or modifying tests, adding a feature or service, or fixing a bug (any behavior change). Triggers - writing tests, spec files, TDD, bug fix, "add a test", jest, pytest, red-green-refactor.
---

# Testing Workflow

- **Every code change needs a failing-first check** - a test, script or command that fails before the change and passes after. Keep it as a test when the path is cheap to test; prefer no new test over a bad one.
- **Bug fixes**: add a test that reproduces the bug BEFORE fixing it, then verify the fix makes it pass.
- **Modified behavior**: update existing tests in the same change, including when a method changes what it returns or throws.
- Read the source file fully before writing tests.
- Use existing test utilities/fixtures from the project (e.g. `test-utils.ts`) - never recreate mocks locally.
- Use parameterized tests (`it.each` / `parametrize`) over copy-paste test blocks.
- Expected values come from an independent source (a literal, a spec, a hand-worked example), never recomputed the way the code computes them; a test that mirrors the implementation passes when both are wrong. A boundary mock's behavior needs one too (a recorded response, the dependency's docs or types): a mock that returns, raises or writes what the real dependency never would passes against behavior that doesn't exist.
- Build in vertical slices: one test plus the code that passes it end to end, then the next. Do not write all tests for a layer before any implementation.
- Run the relevant test file after writing - verify it passes locally before claiming done.
- A flaky test is a bug to fix (race, shared state, real clock, test order), not to rerun: never add a retry, sleep or skip to make it pass. A rerun habit teaches the agent to retry instead of fixing the code.
