# CI Pipeline Stages (GitHub Actions)

This repository uses a two-job GitHub Actions pipeline defined in [.github/workflows/test.yml](.github/workflows/test.yml).

## 1) Foundry Build and Test Job

The first job validates contract quality and behavior using Foundry:

- Checkout: pulls source code and submodules (forge-std).
- Install Foundry: installs forge/cast/anvil toolchain in CI.
- Compile: runs `forge build --sizes` to ensure all contracts compile and to expose bytecode size metrics.
- Test + gas report: runs `forge test --no-match-contract MainnetForkTest --gas-report -vvv`.
  This executes the full unit/invariant suite and prints function-level gas metrics for configured contracts.
- Artifact upload: saves `gas-report.txt` as a downloadable CI artifact for later review.

Fork tests are separated because they need a real Ethereum RPC URL. If `MAINNET_RPC_URL` is provided in repository secrets, the workflow also runs `forge test --match-contract MainnetForkTest -vvv` so fork behavior is tested in CI as well.

## 2) Slither Static Analysis Job

The second job runs after Foundry tests pass:

- Installs Python and `slither-analyzer`.
- Runs `slither . --filter-paths "lib|test|script|cache|out|broadcast"`.

This focuses static analysis on production contract sources and excludes dependency/test/build directories to reduce noise. Slither adds a security-focused layer that complements unit tests by detecting risky patterns such as reentrancy exposure, missing validations, weak access control assumptions, and unsafe arithmetic/logic constructs.

Together, the two jobs give fast feedback on correctness, gas efficiency, and baseline security posture before merge.
