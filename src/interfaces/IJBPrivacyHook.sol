// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IJBDirectory} from "@bananapus/core-v5/src/interfaces/IJBDirectory.sol";
import {IJBPayHook} from "@bananapus/core-v5/src/interfaces/IJBPayHook.sol";
import {IJBProjects} from "@bananapus/core-v5/src/interfaces/IJBProjects.sol";
import {IJBRulesetDataHook} from "@bananapus/core-v5/src/interfaces/IJBRulesetDataHook.sol";
import {IJBTokens} from "@bananapus/core-v5/src/interfaces/IJBTokens.sol";
import {IVerifier} from "./IVerifier.sol";

interface IJBPrivacyHook is IJBPayHook, IJBRulesetDataHook {
    event Deposit(
        uint256 indexed projectId,
        bytes32 indexed commitment,
        uint256 amount,
        address token,
        uint256 leafIndex
    );

    event Withdraw(
        uint256 indexed projectId,
        bytes32 indexed nullifierHash,
        address recipient,
        uint256 amount
    );

    function DIRECTORY() external view returns (IJBDirectory);
    function PROJECTS() external view returns (IJBProjects);
    function TOKENS() external view returns (IJBTokens);
    function verifier() external view returns (IVerifier);

    /// @notice Get the current Merkle root for a project
    function getMerkleRoot(uint256 projectId) external view returns (bytes32);

    /// @notice Get the number of deposits (leaves) for a project
    function getDepositCount(uint256 projectId) external view returns (uint256);

    /// @notice Check if a nullifier hash has been used
    function isNullifierSpent(uint256 projectId, bytes32 nullifierHash) external view returns (bool);

    /// @notice Withdraw tokens using a ZK proof
    /// @param projectId The project ID
    /// @param proof The zkSNARK proof bytes
    /// @param root The Merkle root to verify against
    /// @param nullifierHash The hash of the nullifier (prevents double-spending)
    /// @param recipient The address to receive the tokens
    function withdraw(
        uint256 projectId,
        bytes calldata proof,
        bytes32 root,
        bytes32 nullifierHash,
        address recipient
    ) external;
}

