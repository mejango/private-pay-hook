// SPDX-License-Identifier: MIT
pragma solidity 0.8.23;

import "@bananapus/core-v5/script/helpers/CoreDeploymentLib.sol";

import {Sphinx} from "@sphinx-labs/contracts/SphinxPlugin.sol";
import {Script} from "forge-std/Script.sol";

import {JBPrivacyHook} from "src/JBPrivacyHook.sol";
import {IVerifier} from "src/interfaces/IVerifier.sol";

contract DeployScript is Script, Sphinx {
    /// @notice tracks the deployment of the core contracts for the chain we are deploying to.
    CoreDeployment core;

    /// @notice the salts that are used to deploy the contracts.
    bytes32 PRIVACY_HOOK = "JBPrivacyHook";

    /// @notice tracks the addresses that are required for the chain we are deploying to.
    address trustedForwarder;
    IVerifier verifier;

    function configureSphinx() public override {
        // TODO: Update to contain revnet devs.
        sphinxConfig.projectName = "nana-privacy-hook-v5";
        sphinxConfig.mainnets = ["ethereum", "optimism", "base", "arbitrum"];
        sphinxConfig.testnets = ["ethereum_sepolia", "optimism_sepolia", "base_sepolia", "arbitrum_sepolia"];
    }

    function run() public {
        // Get the deployment addresses for the nana CORE for this chain.
        // We want to do this outside of the `sphinx` modifier.
        core = CoreDeploymentLib.getDeployment(
            vm.envOr("NANA_CORE_DEPLOYMENT_PATH", string("node_modules/@bananapus/core-v5/deployments/"))
        );

        trustedForwarder = core.permissions.trustedForwarder();
        
        // Get verifier address from environment or use a default
        // NOTE: A ZK proof verifier contract must be deployed separately
        // The verifier is circuit-specific and needs to be generated from Circom circuits
        address verifierAddress = vm.envOr("PRIVACY_HOOK_VERIFIER", address(0));
        require(verifierAddress != address(0), "PRIVACY_HOOK_VERIFIER must be set");
        verifier = IVerifier(verifierAddress);

        // Verify we're on a supported chain
        if (
            block.chainid != 1 && block.chainid != 11_155_111 && block.chainid != 10 && block.chainid != 8453
                && block.chainid != 11_155_420 && block.chainid != 84_532 && block.chainid != 42_161
                && block.chainid != 421_614
        ) {
            revert("Invalid RPC / no juice contracts deployed on this network");
        }

        // Perform the deployment transactions.
        deploy();
    }

    function deploy() public sphinx {
        // Deploy the privacy hook.
        new JBPrivacyHook{salt: PRIVACY_HOOK}(
            core.directory, core.permissions, core.projects, core.tokens, verifier, trustedForwarder
        );
    }

    function _isDeployed(
        bytes32 salt,
        bytes memory creationCode,
        bytes memory arguments
    )
        internal
        view
        returns (bool)
    {
        address _deployedTo = vm.computeCreate2Address({
            salt: salt,
            initCodeHash: keccak256(abi.encodePacked(creationCode, arguments)),
            // Arachnid/deterministic-deployment-proxy address.
            deployer: address(0x4e59b44847b379578588920cA78FbF26c0B4956C)
        });

        // Return if code is already present at this address.
        return address(_deployedTo).code.length != 0;
    }
}
