# Bananapus Privacy Hook

A privacy pay hook for Juicebox projects that allows users to deposit funds and receive a hash receipt (like Tornado Cash). Users can later withdraw their tokens to any address using their nullifier and secret, providing privacy for payments.

<details>
  <summary>Table of Contents</summary>
  <ol>
    <li><a href="#usage">Usage</a></li>
  <ul>
    <li><a href="#install">Install</a></li>
    <li><a href="#develop">Develop</a></li>
    <li><a href="#scripts">Scripts</a></li>
    <li><a href="#deployments">Deployments</a></li>
    <ul>
      <li><a href="#with-sphinx">With Sphinx</a></li>
      <li><a href="#without-sphinx">Without Sphinx</a></li>
      </ul>
    <li><a href="#tips">Tips</a></li>
    </ul>
    <li><a href="#repository-layout">Repository Layout</a></li>
    <li><a href="#description">Description</a></li>
  <ul>
    <li><a href="#hooks">Hooks</a></li>
    <li><a href="#flow">Flow</a></li>
    <li><a href="#how-it-works">How It Works</a></li>
    </ul>
    <li><a href="#project-owner-usage-guide">Project Owner Usage Guide</a></li>
  </ol>
</details>

_If you're having trouble understanding this contract, take a look at the [core protocol contracts](https://github.com/Bananapus/nana-core) and the [documentation](https://docs.juicebox.money/) first. If you have questions, reach out on [Discord](https://discord.com/invite/ErQYmth4dS)._

## Usage

### Install

How to install `nana-privacy-hook` in another project.

For projects using `npm` to manage dependencies (recommended):

```bash
npm install @bananapus/privacy-hook
```

For projects using `forge` to manage dependencies (not recommended):

```bash
forge install Bananapus/nana-privacy-hook
```

If you're using `forge` to manage dependencies, add `@bananapus/privacy-hook/=lib/nana-privacy-hook/` to `remappings.txt`. You'll also need to install `nana-privacy-hook`'s dependencies and add similar remappings for them.

### Develop

`nana-privacy-hook` uses [npm](https://www.npmjs.com/) (version >=20.0.0) for package management and the [Foundry](https://github.com/foundry-rs/foundry) development toolchain for builds, tests, and deployments. To get set up, [install Node.js](https://nodejs.org/en/download) and install [Foundry](https://github.com/foundry-rs/foundry):

```bash
curl -L https://foundry.paradigm.xyz | sh
```

You can download and install dependencies with:

```bash
npm ci && forge install
```

If you run into trouble with `forge install`, try using `git submodule update --init --recursive` to ensure that nested submodules have been properly initialized.

Some useful commands:

| Command               | Description                                         |
| --------------------- | --------------------------------------------------- |
| `forge build`         | Compile the contracts and write artifacts to `out`. |
| `forge fmt`           | Lint.                                               |
| `forge test`          | Run the tests.                                      |
| `forge build --sizes` | Get contract sizes.                                 |
| `forge coverage`      | Generate a test coverage report.                    |
| `foundryup`           | Update foundry. Run this periodically.              |
| `forge clean`         | Remove the build artifacts and cache directories.   |

To learn more, visit the [Foundry Book](https://book.getfoundry.sh/) docs.

### Scripts

For convenience, several utility commands are available in `package.json`.

| Command             | Description                                             |
| ------------------- | ------------------------------------------------------- |
| `npm test`          | Run local tests.                                        |
| `npm run test:fork` | Run fork tests (for use in CI).                         |
| `npm run coverage`  | Generate an LCOV test coverage report.                  |
| `npm run artifacts` | Fetch Sphinx artifacts and write them to `deployments/` |

### Deployments

#### With Sphinx

`nana-privacy-hook` manages deployments with [Sphinx](https://www.sphinx.dev). To run the deployment scripts, install the npm `devDependencies` with:

```bash
`npm ci --also=dev`
```

You'll also need to set up a `.env` file based on `.example.env`. Then run one of the following commands:

| Command                   | Description                  |
| ------------------------- | ---------------------------- |
| `npm run deploy:mainnets` | Propose mainnet deployments. |
| `npm run deploy:testnets` | Propose testnet deployments. |

Your teammates can review and approve the proposed deployments in the Sphinx UI. Once approved, the deployments will be executed.

#### Without Sphinx

You can use the Sphinx CLI to run the deployment scripts without paying for Sphinx. First, install the npm `devDependencies` with:

```bash
`npm ci --also=dev`
```

You can deploy the contracts like so:

```bash
PRIVATE_KEY="0x123…" RPC_ETHEREUM_SEPOLIA="https://rpc.ankr.com/eth_sepolia" npx sphinx deploy script/Deploy.s.sol --network ethereum_sepolia
```

This example deploys `nana-privacy-hook` to the Sepolia testnet using the specified private key. You can configure new networks in `foundry.toml`.

### Tips

To view test coverage, run `npm run coverage` to generate an LCOV test report. You can use an extension like [Coverage Gutters](https://marketplace.visualstudio.com/items?itemName=ryanluker.vscode-coverage-gutters) to view coverage in your editor.

If you're using Nomic Foundation's [Solidity](https://marketplace.visualstudio.com/items?itemName=NomicFoundation.hardhat-solidity) extension in VSCode, you may run into LSP errors because the extension cannot find dependencies outside of `lib`. You can often fix this by running:

```bash
forge remappings >> remappings.txt
```

This makes the extension aware of default remappings.

## Repository Layout

The root directory contains this README, an MIT license, and config files. The important source directories are:

```
nana-privacy-hook/
├── script/
│   └── Deploy.s.sol - Deployment script.
├── src/
│   ├── JBPrivacyHook.sol - The main privacy hook contract.
│   └── interfaces/
│       └── IJBPrivacyHook.sol - Privacy hook interface.
└── test/
    └── (test files)
```

Other directories:

```
nana-privacy-hook/
├── .github/
│   └── workflows/ - CI/CD workflows.
└── deployments/ - Sphinx deployment logs.
```

## Description

The privacy hook allows Juicebox projects to accept payments privately. When a user pays a project using this hook:

1. **No tokens are minted** - The payment is recorded but no project tokens are minted (weight = 0)
2. **User receives a hash receipt** - The user provides a commitment hash (computed from a nullifier and secret)
3. **Later withdrawal** - The user can withdraw their tokens to any address by providing the nullifier, secret, and a Merkle proof

This provides privacy similar to Tornado Cash - the deposit and withdrawal addresses cannot be linked together.

### Hooks

This contract is both a _data hook_ and a _pay hook_. Data hooks receive information about a payment and put together a payload for the pay hook to execute.

Juicebox projects can specify a data hook in their `JBRulesetMetadata`. When someone attempts to pay or redeem from the project, the project's terminal records the payment in the terminal store, passing information about the payment to the data hook in the process. The data hook responds with a list of payloads – each payload specifies the address of a pay hook, as well as some custom data and an amount of funds to send to that pay hook.

Each pay hook can then execute custom behavior based on the custom data (and funds) they receive.

### Flow

At a high level:

```mermaid
sequenceDiagram
    participant User
    participant Terminal
    participant Privacy Hook
    participant Project
    Note right of User: User generates nullifier & secret
    User->>Terminal: pay() with commitment hash in metadata
    Terminal->>Privacy Hook: beforePayRecordedWith()
    Privacy Hook->>Terminal: Returns weight 0, pay hook spec
    Terminal->>Privacy Hook: afterPayRecordedWith()
    Privacy Hook->>Privacy Hook: Store commitment in Merkle tree
    Note left of Privacy Hook: No tokens minted
    Note right of User: Later, user wants to withdraw
    User->>Privacy Hook: withdraw(nullifier, secret, recipient, proof)
    Privacy Hook->>Privacy Hook: Verify Merkle proof
    Privacy Hook->>Project: mintTokensOf() to recipient
```

1. **Deposit (Payment)**:
   - User generates a `nullifier` and `secret` off-chain
   - User computes `commitment = keccak256(nullifier || secret)`
   - User calls the terminal's `pay()` function with the commitment in the payment metadata
   - The privacy hook stores the commitment in a Merkle tree and returns weight 0 (no tokens minted)
   - User receives a hash receipt (the commitment)

2. **Withdrawal**:
   - User calls `withdraw()` on the privacy hook with:
     - `nullifier` - The secret number
     - `secret` - Another secret number
     - `recipient` - The address to receive tokens
     - `merkleProof` - Proof that the commitment exists in the tree
   - The hook verifies:
     - The commitment matches `keccak256(nullifier || secret)`
     - The Merkle proof is valid
     - The nullifier hasn't been spent
   - The hook mints tokens to the recipient based on the stored deposit amount and weight
   - The nullifier is marked as spent to prevent double-spending

### How It Works

The privacy hook uses an incremental Merkle tree (similar to Tornado Cash) to track deposits:

- **Commitments**: Each deposit creates a commitment hash stored in the Merkle tree
- **Merkle Tree**: Uses an incremental Merkle tree with root history (last 30 roots)
- **Nullifiers**: Prevents double-spending by tracking spent nullifier hashes
- **Per-Project Trees**: Each project has its own isolated Merkle tree

**Privacy Properties**:
- Deposit and withdrawal addresses cannot be linked (unless the same commitment is reused)
- The commitment hash reveals nothing about the nullifier/secret
- Multiple deposits "mix" together, providing anonymity through the crowd

**Current Implementation**:
- Uses keccak256 for hashing (can be upgraded to MiMC/ZK proofs later)
- Direct hash verification (no ZK proofs yet, but structure supports it)
- Gas-efficient: No per-project contract deployments, shared zero computation

## Project Owner Usage Guide

### Setting Up the Privacy Hook

1. Deploy the privacy hook (or use an existing deployment)
2. Set the privacy hook as your project's data hook in your ruleset metadata
3. Users can now make private payments to your project

### How Users Make Private Payments

Users need to:

1. Generate a nullifier and secret (random 32-byte values)
2. Compute `commitment = keccak256(nullifier || secret)`
3. Include the commitment in the payment metadata when calling `pay()`
4. Store the nullifier and secret securely (they're needed for withdrawal)

### Withdrawal Process

Users can withdraw by:

1. Reconstructing the Merkle tree from deposit events
2. Generating a Merkle proof for their commitment
3. Calling `withdraw(projectId, nullifier, secret, recipient, merkleProof)`

### Important Notes

- **No tokens minted on payment**: Users don't receive tokens immediately - they must withdraw later
- **Nullifier reuse**: Each nullifier can only be used once per project
- **Merkle proof required**: Users need to track deposit events to generate proofs
- **Privacy depends on mixing**: More deposits = better privacy (like Tornado Cash)

### Future Enhancements

The current implementation uses direct hash verification. Future versions could:
- Add ZK proof support for true privacy (no need to reveal nullifier/secret)
- Support relayer fees for gasless withdrawals
- Add support for different deposit denominations
