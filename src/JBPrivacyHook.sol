// SPDX-License-Identifier: MIT
pragma solidity 0.8.23;

import {JBPermissioned} from "@bananapus/core-v5/src/abstract/JBPermissioned.sol";
import {IJBController} from "@bananapus/core-v5/src/interfaces/IJBController.sol";
import {IJBDirectory} from "@bananapus/core-v5/src/interfaces/IJBDirectory.sol";
import {IJBPayHook} from "@bananapus/core-v5/src/interfaces/IJBPayHook.sol";
import {IJBPermissioned} from "@bananapus/core-v5/src/interfaces/IJBPermissioned.sol";
import {IJBPermissions} from "@bananapus/core-v5/src/interfaces/IJBPermissions.sol";
import {IJBProjects} from "@bananapus/core-v5/src/interfaces/IJBProjects.sol";
import {IJBRulesetDataHook} from "@bananapus/core-v5/src/interfaces/IJBRulesetDataHook.sol";
import {IJBTerminal} from "@bananapus/core-v5/src/interfaces/IJBTerminal.sol";
import {IJBTokens} from "@bananapus/core-v5/src/interfaces/IJBTokens.sol";
import {JBConstants} from "@bananapus/core-v5/src/libraries/JBConstants.sol";
import {JBMetadataResolver} from "@bananapus/core-v5/src/libraries/JBMetadataResolver.sol";
import {JBRulesetMetadataResolver} from "@bananapus/core-v5/src/libraries/JBRulesetMetadataResolver.sol";
import {JBAfterPayRecordedContext} from "@bananapus/core-v5/src/structs/JBAfterPayRecordedContext.sol";
import {JBBeforePayRecordedContext} from "@bananapus/core-v5/src/structs/JBBeforePayRecordedContext.sol";
import {JBBeforeCashOutRecordedContext} from "@bananapus/core-v5/src/structs/JBBeforeCashOutRecordedContext.sol";
import {JBCashOutHookSpecification} from "@bananapus/core-v5/src/structs/JBCashOutHookSpecification.sol";
import {JBPayHookSpecification} from "@bananapus/core-v5/src/structs/JBPayHookSpecification.sol";
import {JBRuleset} from "@bananapus/core-v5/src/structs/JBRuleset.sol";
import {IERC20} from "@openzeppelin/contracts/interfaces/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {ERC2771Context} from "@openzeppelin/contracts/metatx/ERC2771Context.sol";
import {Context} from "@openzeppelin/contracts/utils/Context.sol";

import {IJBPrivacyHook} from "./interfaces/IJBPrivacyHook.sol";
import {IVerifier} from "./interfaces/IVerifier.sol";

/// @custom:benediction DEVS BENEDICAT ET PROTEGAT CONTRACTVS MEAM
/// @notice A privacy pay hook that allows users to deposit funds and receive a hash receipt.
/// Users can later withdraw their tokens to any address using the nullifier and secret.
/// No project tokens are minted on payment (weight of 0), tokens are minted only on withdrawal.
/// @dev Inspired by Tornado Cash's privacy mechanism using commitments and nullifiers.
contract JBPrivacyHook is JBPermissioned, ERC2771Context, IJBPrivacyHook {
    using SafeERC20 for IERC20;
    using JBRulesetMetadataResolver for JBRuleset;

    //*********************************************************************//
    // --------------------------- custom errors ------------------------- //
    //*********************************************************************//

    error JBPrivacyHook_CommitmentNotFound();
    error JBPrivacyHook_InvalidMerkleProof();
    error JBPrivacyHook_NullifierAlreadySpent();
    error JBPrivacyHook_Unauthorized(address caller);
    error JBPrivacyHook_InvalidCommitment();

    //*********************************************************************//
    // -------------------- public immutable properties ------------------ //
    //*********************************************************************//

    /// @notice The directory of terminals and controllers.
    IJBDirectory public immutable override DIRECTORY;

    /// @notice The project registry.
    IJBProjects public immutable override PROJECTS;

    /// @notice The token registry.
    IJBTokens public immutable override TOKENS;

    /// @notice The ZK proof verifier contract.
    IVerifier public immutable override verifier;

    //*********************************************************************//
    // --------------------- public stored properties -------------------- //
    //*********************************************************************//

    /// @notice The Merkle tree height (20 levels = 2^20 = ~1M leaves).
    uint32 public constant MERKLE_TREE_HEIGHT = 20;

    /// @notice The root history size (tracks last 30 roots per project).
    uint32 public constant ROOT_HISTORY_SIZE = 30;

    /// @notice Precomputed zero values for each level (shared across all projects).
    /// @custom:param level The level index (0 to MERKLE_TREE_HEIGHT-1).
    mapping(uint256 level => bytes32) public zeros;

    /// @notice Filled subtrees for each project's Merkle tree.
    /// @custom:param projectId The ID of the project.
    /// @custom:param level The level index.
    mapping(uint256 projectId => mapping(uint256 level => bytes32)) public filledSubtrees;

    /// @notice Root history for each project's Merkle tree.
    /// @custom:param projectId The ID of the project.
    /// @custom:param rootIndex The root index in the history (0 to ROOT_HISTORY_SIZE-1).
    mapping(uint256 projectId => mapping(uint256 rootIndex => bytes32)) public roots;

    /// @notice Current root index for each project.
    /// @custom:param projectId The ID of the project.
    mapping(uint256 projectId => uint32) public currentRootIndex;

    /// @notice Next leaf index for each project.
    /// @custom:param projectId The ID of the project.
    mapping(uint256 projectId => uint32) public nextIndex;

    /// @notice The Merkle root for each project's deposit tree.
    /// @custom:param projectId The ID of the project.
    mapping(uint256 projectId => bytes32) public override getMerkleRoot;

    /// @notice The number of deposits (leaves) for each project.
    /// @custom:param projectId The ID of the project.
    mapping(uint256 projectId => uint256) public override getDepositCount;

    /// @notice The amount and weight stored with each commitment for withdrawal calculation.
    /// @dev This is stored for reference, but depositInfoByNullifier is used for withdrawals.
    /// @custom:param projectId The ID of the project.
    /// @custom:param commitment The commitment hash (keccak256(nullifier || secret)).
    mapping(uint256 projectId => mapping(bytes32 commitment => DepositInfo)) public depositInfo;

    /// @notice The amount and weight stored with each nullifier hash for withdrawal calculation.
    /// @dev This stores the payment amount and ruleset weight at deposit time.
    ///      The weight is stored so withdrawal uses the correct weight, not the current weight.
    ///      Amount is the payment amount (context.amount.value).
    ///      Weight is the ruleset weight at payment time (context.weight).
    /// @custom:param projectId The ID of the project.
    /// @custom:param nullifierHash The hash of the nullifier (keccak256(nullifier)).
    mapping(uint256 projectId => mapping(bytes32 nullifierHash => DepositInfo)) public depositInfoByNullifier;

    /// @notice Whether a nullifier hash has been spent for a project.
    /// @custom:param projectId The ID of the project.
    /// @custom:param nullifierHash The hash of the nullifier.
    mapping(uint256 projectId => mapping(bytes32 nullifierHash => bool)) public override isNullifierSpent;

    /// @notice Deposit information stored with each commitment.
    struct DepositInfo {
        uint256 amount;
        uint256 weight;
        uint256 currency;
        uint8 decimals;
    }

    //*********************************************************************//
    // ---------------------------- constructor -------------------------- //
    //*********************************************************************//

    /// @param directory The directory of terminals and controllers.
    /// @param permissions The permissions contract.
    /// @param projects The project registry.
    /// @param tokens The token registry.
    /// @param verifier_ The ZK proof verifier contract.
    /// @param trustedForwarder A trusted forwarder of transactions to this contract.
    constructor(
        IJBDirectory directory,
        IJBPermissions permissions,
        IJBProjects projects,
        IJBTokens tokens,
        IVerifier verifier_,
        address trustedForwarder
    )
        JBPermissioned(permissions)
        ERC2771Context(trustedForwarder)
    {
        DIRECTORY = directory;
        PROJECTS = projects;
        TOKENS = tokens;
        verifier = verifier_;

        // Precompute and store zeros: zero[i] = hashLeftRight(zero[i-1], zero[i-1])
        // These are shared across all projects to save gas
        // The final currentZero after the loop is the empty tree root
        bytes32 currentZero = bytes32(0);
        for (uint32 i = 0; i < MERKLE_TREE_HEIGHT; i++) {
            zeros[i] = currentZero;
            currentZero = _hashLeftRight(currentZero, currentZero);
        }
        // Store the empty tree root for initialization
        // This will be used when initializing new projects
        zeros[MERKLE_TREE_HEIGHT] = currentZero;
    }

    //*********************************************************************//
    // ------------------------- external views -------------------------- //
    //*********************************************************************//

    /// @notice The `IJBRulesetDataHook` implementation.
    /// @dev Two modes:
    ///      1. Privacy mode: If commitment and nullifierHash are provided in metadata:
    ///         - Returns weight 0 to prevent token minting
    ///         - Sets up pay hook to store commitment for later withdrawal
    ///      2. Normal mode: If no commitment/nullifierHash provided:
    ///         - Returns context.weight to allow normal token minting
    ///         - No pay hook specification (tokens minted directly)
    /// @param context Payment context passed to the data hook by `terminalStore.recordPaymentFrom(...)`.
    /// @return weight 0 if privacy mode, context.weight if normal mode.
    /// @return hookSpecifications Pay hook specification if privacy mode, empty if normal mode.
    function beforePayRecordedWith(JBBeforePayRecordedContext calldata context)
        external
        view
        override
        returns (uint256 weight, JBPayHookSpecification[] memory hookSpecifications)
    {
        // Extract commitment and nullifierHash from metadata
        // commitment = keccak256(nullifier || secret) - stored in Merkle tree
        // nullifierHash = keccak256(nullifier) - used for double-spend prevention and deposit lookup
        bytes4 commitmentId = JBMetadataResolver.getId("commitment");
        bytes4 nullifierHashId = JBMetadataResolver.getId("nullifierHash");
        
        (bool commitmentExists, bytes memory commitmentData) =
            JBMetadataResolver.getDataFor(commitmentId, context.metadata);
        (bool nullifierHashExists, bytes memory nullifierHashData) =
            JBMetadataResolver.getDataFor(nullifierHashId, context.metadata);

        // Privacy mode: commitment and nullifierHash provided
        if (commitmentExists && nullifierHashExists) {
            bytes32 commitment = abi.decode(commitmentData, (bytes32));
            bytes32 nullifierHash = abi.decode(nullifierHashData, (bytes32));

            // Return weight 0 to prevent token minting
            weight = 0;

            // Return specification to call this contract as pay hook
            hookSpecifications = new JBPayHookSpecification[](1);
            hookSpecifications[0] = JBPayHookSpecification({
                hook: IJBPayHook(this),
                amount: context.amount.value,
                metadata: abi.encode(commitment, nullifierHash)
            });
        } else {
            // Normal mode: no commitment/nullifierHash provided
            // Return the actual weight to allow normal token minting
            weight = context.weight;
            
            // No pay hook specification - tokens will be minted directly
            hookSpecifications = new JBPayHookSpecification[](0);
        }
    }

    /// @notice To fulfill the `IJBRulesetDataHook` interface.
    /// @dev Pass cash out context back to the terminal without changes.
    /// @param context The cash out context passed in by the terminal.
    function beforeCashOutRecordedWith(JBBeforeCashOutRecordedContext calldata context)
        external
        pure
        override
        returns (uint256, uint256, uint256, JBCashOutHookSpecification[] memory hookSpecifications)
    {
        return (context.cashOutTaxRate, context.cashOutCount, context.totalSupply, hookSpecifications);
    }

    /// @notice Required by the `IJBRulesetDataHook` interfaces. Return true to allow minting on withdrawal.
    function hasMintPermissionFor(uint256, JBRuleset memory, address addr) external view override returns (bool) {
        return addr == address(this);
    }

    //*********************************************************************//
    // -------------------------- public views --------------------------- //
    //*********************************************************************//

    function supportsInterface(bytes4 interfaceId) public pure override returns (bool) {
        return interfaceId == type(IJBRulesetDataHook).interfaceId || interfaceId == type(IJBPayHook).interfaceId
            || interfaceId == type(IJBPrivacyHook).interfaceId || interfaceId == type(IJBPermissioned).interfaceId
            || interfaceId == type(IERC165).interfaceId;
    }

    //*********************************************************************//
    // -------------------------- internal views ------------------------- //
    //*********************************************************************//

    /// @dev `ERC-2771` specifies the context as being a single address (20 bytes).
    function _contextSuffixLength() internal view override(ERC2771Context, Context) returns (uint256) {
        return super._contextSuffixLength();
    }

    /// @notice The calldata. Preferred to use over `msg.data`.
    /// @return calldata The `msg.data` of this call.
    function _msgData() internal view override(ERC2771Context, Context) returns (bytes calldata) {
        return ERC2771Context._msgData();
    }

    /// @notice The message's sender. Preferred to use over `msg.sender`.
    /// @return sender The address which sent this call.
    function _msgSender() internal view override(ERC2771Context, Context) returns (address sender) {
        return ERC2771Context._msgSender();
    }

    /// @notice Initialize Merkle tree state for a project (if not already initialized).
    /// @param projectId The project ID.
    function _initializeProjectTree(uint256 projectId) internal {
        // Only initialize if this is the first deposit
        if (nextIndex[projectId] == 0) {
            // Initialize filled subtrees with zeros
            for (uint32 i = 0; i < MERKLE_TREE_HEIGHT; i++) {
                filledSubtrees[projectId][i] = zeros[i];
            }
            // Initialize root with the empty tree root
            // This is precomputed in the constructor and stored at zeros[MERKLE_TREE_HEIGHT]
            roots[projectId][0] = zeros[MERKLE_TREE_HEIGHT];
            currentRootIndex[projectId] = 0;
        }
    }

    /// @notice Hash two tree leaves together.
    /// @param _left The left leaf.
    /// @param _right The right leaf.
    /// @return The hash of the two leaves.
    function _hashLeftRight(bytes32 _left, bytes32 _right) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(_left, _right));
    }

    /// @notice Insert a commitment into the Merkle tree and update the root.
    /// @param projectId The project ID.
    /// @param commitment The commitment hash to insert.
    /// @param amount The amount paid.
    /// @param weight The weight at deposit time.
    /// @param currency The currency of the amount.
    /// @param decimals The decimals of the amount.
    /// @return leafIndex The index of the inserted leaf.
    /// @return newRoot The new Merkle root after insertion.
    function _insertCommitment(
        uint256 projectId,
        bytes32 commitment,
        uint256 amount,
        uint256 weight,
        uint256 currency,
        uint8 decimals
    ) internal returns (uint32 leafIndex, bytes32 newRoot) {
        // Initialize tree state for this project if needed
        _initializeProjectTree(projectId);

        // Get next index
        uint32 _nextIndex = nextIndex[projectId];
        require(_nextIndex != uint32(2) ** MERKLE_TREE_HEIGHT, "Merkle tree is full. No more leaves can be added");

        // Insert leaf into Merkle tree - compute root
        bytes32 computedRoot = _computeMerkleRoot(projectId, commitment, _nextIndex);

        // Update root history
        uint32 newRootIndex = (currentRootIndex[projectId] + 1) % ROOT_HISTORY_SIZE;
        currentRootIndex[projectId] = newRootIndex;
        roots[projectId][newRootIndex] = computedRoot;
        nextIndex[projectId] = _nextIndex + 1;

        // Store deposit info
        depositInfo[projectId][commitment] = DepositInfo({
            amount: amount,
            weight: weight,
            currency: currency,
            decimals: decimals
        });

        // Update deposit count and root
        getDepositCount[projectId] = _nextIndex + 1;
        getMerkleRoot[projectId] = computedRoot;

        leafIndex = _nextIndex;
        newRoot = computedRoot;
    }

    /// @notice Compute the Merkle root after inserting a commitment at a given index.
    /// @param projectId The project ID.
    /// @param commitment The commitment hash to insert.
    /// @param leafIndex The index where the leaf is being inserted.
    /// @return The computed Merkle root.
    function _computeMerkleRoot(uint256 projectId, bytes32 commitment, uint32 leafIndex) internal returns (bytes32) {
        uint32 currentIndex = leafIndex;
        bytes32 currentLevelHash = commitment;

        for (uint32 i = 0; i < MERKLE_TREE_HEIGHT; i++) {
            if (currentIndex % 2 == 0) {
                filledSubtrees[projectId][i] = currentLevelHash;
                currentLevelHash = _hashLeftRight(currentLevelHash, zeros[i]);
            } else {
                currentLevelHash = _hashLeftRight(filledSubtrees[projectId][i], currentLevelHash);
            }
            currentIndex /= 2;
        }

        return currentLevelHash;
    }

    //*********************************************************************//
    // ---------------------- external transactions ---------------------- //
    //*********************************************************************//

    /// @notice Store commitment when payment is recorded (privacy mode only).
    /// @dev This is called by the terminal after payment is recorded, but only in privacy mode.
    ///      In normal mode, this function should not be called (no pay hook specification).
    /// @param context The pay context passed in by the terminal.
    function afterPayRecordedWith(JBAfterPayRecordedContext calldata context) external payable override {
        // Make sure only the project's payment terminals can access this function.
        if (!DIRECTORY.isTerminalOf(context.projectId, IJBTerminal(msg.sender))) {
            revert JBPrivacyHook_Unauthorized(msg.sender);
        }

        // Parse the commitment and nullifierHash from metadata
        // If this function is called, we expect privacy mode metadata
        if (context.hookMetadata.length == 0) {
            revert JBPrivacyHook_InvalidCommitment();
        }
        
        (bytes32 commitment, bytes32 nullifierHash) = abi.decode(context.hookMetadata, (bytes32, bytes32));

        // Insert commitment into Merkle tree with deposit info
        (uint32 leafIndex,) = _insertCommitment({
            projectId: context.projectId,
            commitment: commitment,
            amount: context.forwardedAmount.value,
            weight: context.weight,
            currency: context.amount.currency,
            decimals: context.amount.decimals
        });

        // Store deposit info by nullifierHash for withdrawal lookup
        // IMPORTANT: We store the weight from the ruleset at PAYMENT TIME (context.weight)
        // This ensures withdrawal uses the correct weight, even if the ruleset changes later
        depositInfoByNullifier[context.projectId][nullifierHash] = DepositInfo({
            amount: context.forwardedAmount.value,  // The actual payment amount
            weight: context.weight,                 // Ruleset weight at payment time
            currency: context.amount.currency,
            decimals: context.amount.decimals
        });

        emit Deposit({
            projectId: context.projectId,
            commitment: commitment,
            amount: context.forwardedAmount.value,
            token: context.forwardedAmount.token,
            leafIndex: leafIndex
        });
    }

    /// @notice Withdraw tokens using a ZK proof.
    /// @param projectId The project ID.
    /// @param proof The zkSNARK proof bytes.
    /// @param root The Merkle root to verify against.
    /// @param nullifierHash The hash of the nullifier (prevents double-spending).
    /// @param recipient The address to receive the tokens.
    function withdraw(
        uint256 projectId,
        bytes calldata proof,
        bytes32 root,
        bytes32 nullifierHash,
        address recipient
    ) external override {
        // Check if nullifier has already been spent
        if (isNullifierSpent[projectId][nullifierHash]) {
            revert JBPrivacyHook_NullifierAlreadySpent();
        }

        // Verify root is known (in the root history)
        if (!_isKnownRoot(projectId, root)) {
            revert JBPrivacyHook_InvalidMerkleProof();
        }

        // Verify ZK proof
        // The proof proves:
        // 1. Knowledge of a nullifier and secret that hash to the nullifierHash
        // 2. Knowledge of a commitment = hash(nullifier, secret) in the Merkle tree
        // 3. The commitment exists at the given root
        // Without revealing the nullifier, secret, or which commitment
        uint256[6] memory input = [
            uint256(root), // merkle root
            uint256(nullifierHash), // nullifier hash
            uint256(uint160(recipient)), // recipient address
            0, // relayer address (not used, set to 0)
            0, // fee amount (not used, set to 0)
            0 // refund (not used, set to 0)
        ];

        if (!verifier.verifyProof(proof, input)) {
            revert JBPrivacyHook_InvalidMerkleProof();
        }

        // Get deposit info for this nullifier hash
        DepositInfo memory info = depositInfoByNullifier[projectId][nullifierHash];
        if (info.amount == 0) {
            revert JBPrivacyHook_CommitmentNotFound();
        }

        // Mark nullifier as spent (prevents double-spending)
        isNullifierSpent[projectId][nullifierHash] = true;

        // Calculate token count using the weight and amount stored at DEPOSIT TIME
        // IMPORTANT: We use info.weight (stored at payment time), NOT the current ruleset weight
        // This ensures users get the correct number of tokens based on the ruleset when they paid
        // The weight is a fixed point number with 18 decimals
        // tokenCount = amount * weight / 10^decimals
        uint256 tokenCount = (info.amount * info.weight) / (10 ** info.decimals);

        // Mint tokens to recipient
        // This takes the reserved rate into account
        IJBController(address(DIRECTORY.controllerOf(projectId))).mintTokensOf({
            projectId: projectId,
            tokenCount: tokenCount,
            beneficiary: recipient,
            memo: "",
            useReservedPercent: true
        });

        emit Withdraw({
            projectId: projectId,
            nullifierHash: nullifierHash,
            recipient: recipient,
            amount: tokenCount
        });
    }

    /// @notice Check if a root is known in a project's root history.
    /// @param projectId The project ID.
    /// @param _root The root to check.
    /// @return Whether the root is known.
    function _isKnownRoot(uint256 projectId, bytes32 _root) internal view returns (bool) {
        if (_root == 0) {
            return false;
        }
        uint32 _currentRootIndex = currentRootIndex[projectId];
        uint32 i = _currentRootIndex;
        do {
            if (_root == roots[projectId][i]) {
                return true;
            }
            if (i == 0) {
                i = ROOT_HISTORY_SIZE;
            }
            i--;
        } while (i != _currentRootIndex);
        return false;
    }
}

