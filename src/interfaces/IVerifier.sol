// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @notice Interface for ZK proof verifier (zkSNARK)
/// @dev Based on Tornado Cash's verifier interface
interface IVerifier {
    /// @notice Verify a zkSNARK proof
    /// @param proof The zkSNARK proof bytes
    /// @param input The public inputs to the circuit:
    ///   - input[0] = merkle root
    ///   - input[1] = nullifier hash
    ///   - input[2] = recipient address
    ///   - input[3] = relayer address (not used, set to 0)
    ///   - input[4] = fee amount (not used, set to 0)
    ///   - input[5] = refund amount (not used, set to 0)
    /// @return Whether the proof is valid
    function verifyProof(bytes memory proof, uint256[6] memory input) external view returns (bool);
}

