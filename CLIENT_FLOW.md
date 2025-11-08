# Client-Side Flow for Privacy Hook

## Understanding Commitments and Nullifiers

### What is a Commitment?
A **commitment** is a cryptographic hash that represents a deposit without revealing the secrets that created it. It's like a sealed envelope - you can prove you know what's inside without opening it.

- `commitment = keccak256(nullifier || secret)`
- The commitment is stored in the Merkle tree
- It does NOT contain the amount - the amount is stored separately

### What is a Nullifier Hash?
A **nullifier hash** is used to prevent double-spending. It's a hash of the nullifier that can be revealed during withdrawal without revealing the nullifier itself.

- `nullifierHash = keccak256(nullifier)`
- Each nullifier can only be used once (double-spend prevention)
- The nullifier itself is kept secret

### The Relationship
- **Commitment**: Proves you have a valid deposit in the tree
- **Nullifier Hash**: Prevents you from withdrawing the same deposit twice
- **Amount**: Stored separately, associated with the nullifierHash

## Client-Side Flow

### Step 1: Generate Secrets (Before Payment)

```javascript
// Generate random 32-byte values
const nullifier = ethers.randomBytes(32);  // Secret number 1
const secret = ethers.randomBytes(32);     // Secret number 2

// Compute commitment and nullifierHash
const commitment = ethers.keccak256(
  ethers.concat([nullifier, secret])
);
const nullifierHash = ethers.keccak256(nullifier);

// Store these securely! You'll need them for withdrawal
// - nullifier: needed to generate ZK proof
// - secret: needed to generate ZK proof
// - nullifierHash: needed for withdrawal
// - commitment: optional, for verification
```

### Step 2: Make Payment with Metadata

```javascript
// Prepare payment metadata
const metadata = {
  commitment: commitment,        // bytes32
  nullifierHash: nullifierHash   // bytes32
};

// Encode metadata for Juicebox
const encodedMetadata = JBMetadataResolver.encodeDataFor(
  JBMetadataResolver.getId("commitment"),
  commitment,
  JBMetadataResolver.encodeDataFor(
    JBMetadataResolver.getId("nullifierHash"),
    nullifierHash,
    ""
  )
);

// Make payment
await terminal.pay({
  projectId: projectId,
  amount: ethers.parseEther("1.0"),  // Amount to pay
  metadata: encodedMetadata,
  // ... other params
});
```

### Step 3: Store Your Secrets Securely

```javascript
// IMPORTANT: Store these for later withdrawal
const depositNote = {
  nullifier: nullifier,
  secret: secret,
  nullifierHash: nullifierHash,
  commitment: commitment,
  projectId: projectId,
  amount: ethers.parseEther("1.0"),  // Amount you paid
  // Store timestamp, etc.
};

// Save to secure storage (encrypted local storage, hardware wallet, etc.)
localStorage.setItem(`deposit_${nullifierHash}`, JSON.stringify(depositNote));
```

### Step 4: Withdraw (Later)

```javascript
// Retrieve your deposit note
const depositNote = JSON.parse(
  localStorage.getItem(`deposit_${nullifierHash}`)
);

// Get current Merkle root from the contract
const root = await privacyHook.getMerkleRoot(projectId);

// Generate Merkle proof (you need to track all deposits or query events)
// This is complex - you may want to use a service or library
const merkleProof = await generateMerkleProof(
  commitment,
  root,
  allDeposits  // Array of all commitments in the tree
);

// Generate ZK proof using a library like snarkjs
// This proves you know nullifier/secret without revealing them
const zkProof = await generateZKProof({
  nullifier: depositNote.nullifier,
  secret: depositNote.secret,
  root: root,
  nullifierHash: depositNote.nullifierHash,
  recipient: recipientAddress,
  relayer: address(0),  // No relayer
  fee: 0,
  merkleProof: merkleProof
});

// Withdraw
await privacyHook.withdraw(
  projectId,
  zkProof.proof,           // bytes calldata proof
  root,                    // bytes32 root
  depositNote.nullifierHash, // bytes32 nullifierHash
  recipientAddress,       // address recipient
  address(0),             // address relayer (or address(0))
  0                        // uint256 fee
);
```

## Key Points

1. **Commitment ≠ Amount**: The commitment is a cryptographic hash, not the payment amount
2. **Amount is Stored Separately**: The contract stores the amount and weight with the nullifierHash
3. **Weight is Stored at Deposit Time**: The weight from the ruleset at payment time is stored, so withdrawal uses the correct weight
4. **Secrets Must Be Kept Secret**: Never reveal nullifier or secret - only use them to generate ZK proofs
5. **NullifierHash is Public**: It's okay to reveal nullifierHash - it's already public in the ZK proof

## Privacy Properties

- **Deposit Privacy**: The commitment doesn't reveal which user made it
- **Withdrawal Privacy**: The ZK proof doesn't reveal which commitment you're withdrawing
- **Unlinkability**: Deposits and withdrawals cannot be linked together (unless you reuse the same nullifierHash)
- **Double-Spend Prevention**: Each nullifierHash can only be used once

