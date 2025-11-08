// SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import /* {*} from */ "@bananapus/core-v5/test/helpers/TestBaseWorkflow.sol";

import "@bananapus/core-v5/src/interfaces/IJBController.sol";
import "@bananapus/core-v5/src/interfaces/IJBDirectory.sol";
import "@bananapus/core-v5/src/interfaces/IJBTerminal.sol";
import "@bananapus/core-v5/src/libraries/JBConstants.sol";
import "@bananapus/core-v5/src/libraries/JBMetadataResolver.sol";
import {JBRulesetMetadataResolver} from "@bananapus/core-v5/src/libraries/JBRulesetMetadataResolver.sol";

import "forge-std/Test.sol";

import "src/JBPrivacyHook.sol";
import "src/interfaces/IJBPrivacyHook.sol";
import "src/interfaces/IVerifier.sol";

/// @notice Unit tests for `JBPrivacyHook`.
contract Test_PrivacyHook_Unit is TestBaseWorkflow, JBTest {
    using JBRulesetMetadataResolver for JBRulesetMetadata;

    JBPrivacyHook hook;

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

    IJBMultiTerminal multiTerminal = IJBMultiTerminal(makeAddr("IJBMultiTerminal"));
    IJBProjects projects = IJBProjects(makeAddr("IJBProjects"));
    IJBPermissions permissions = IJBPermissions(makeAddr("IJBPermissions"));
    IJBController controller = IJBController(makeAddr("controller"));
    IJBDirectory directory = IJBDirectory(makeAddr("directory"));
    IJBTokens tokens = IJBTokens(makeAddr("tokens"));

    address terminalStore = makeAddr("terminalStore");
    address trustedForwarder = makeAddr("trustedForwarder");

    address dude = makeAddr("dude");
    address owner = makeAddr("owner");
    address recipient = makeAddr("recipient");

    // Mock verifier for testing
    MockVerifier verifier;

    uint256 projectId = 69;
    uint256 weight = 1e18; // 1 token per unit

    bytes32 nullifier = keccak256("nullifier");
    bytes32 secret = keccak256("secret");
    bytes32 commitment = keccak256(abi.encodePacked(nullifier, secret));
    bytes32 nullifierHash = keccak256(abi.encodePacked(nullifier));

    JBBeforePayRecordedContext beforePayRecordedContext;
    JBAfterPayRecordedContext afterPayRecordedContext;

    function setUp() public override {
        // Fund the test contract with ETH for payable function calls
        vm.deal(address(this), 10 ether);
        // Create context for payment
        beforePayRecordedContext = JBBeforePayRecordedContext({
        terminal: address(multiTerminal),
        payer: dude,
        amount: JBTokenAmount({
                token: JBConstants.NATIVE_TOKEN,
            value: 1 ether,
            decimals: 18,
            currency: uint32(uint160(JBConstants.NATIVE_TOKEN))
        }),
        projectId: projectId,
        rulesetId: 0,
        beneficiary: dude,
            weight: uint112(weight),
        reservedPercent: 0,
        metadata: ""
    });

        afterPayRecordedContext = JBAfterPayRecordedContext({
        payer: dude,
        projectId: projectId,
        rulesetId: 0,
        amount: JBTokenAmount({
            token: JBConstants.NATIVE_TOKEN,
            value: 1 ether,
            decimals: 18,
            currency: uint32(uint160(JBConstants.NATIVE_TOKEN))
        }),
        forwardedAmount: JBTokenAmount({
            token: JBConstants.NATIVE_TOKEN,
            value: 1 ether,
            decimals: 18,
            currency: uint32(uint160(JBConstants.NATIVE_TOKEN))
        }),
            weight: uint112(weight),
            newlyIssuedTokenCount: 0,
        beneficiary: dude,
            hookMetadata: abi.encode(commitment, nullifierHash),
        payerMetadata: ""
    });

        // Deploy mock verifier
        verifier = new MockVerifier();

        // Deploy the privacy hook
        hook = new JBPrivacyHook(directory, permissions, projects, tokens, verifier, trustedForwarder);

        // Setup mocks
        vm.mockCall(address(directory), abi.encodeWithSelector(IJBDirectory.controllerOf.selector, projectId), abi.encode(controller));
        vm.mockCall(address(directory), abi.encodeWithSelector(IJBDirectory.isTerminalOf.selector, projectId, multiTerminal), abi.encode(true));
        vm.mockCall(address(tokens), abi.encodeWithSelector(IJBTokens.tokenOf.selector, projectId), abi.encode(makeAddr("projectToken")));
    }

    function test_beforePayRecordedWith_PrivacyMode_ReturnsWeightZero() public {
        // Add commitment and nullifierHash to metadata (privacy mode)
        // IMPORTANT: getId uses address(this), so we need to use the hook's address
        bytes4 commitmentId = JBMetadataResolver.getId("commitment", address(hook));
        bytes4 nullifierHashId = JBMetadataResolver.getId("nullifierHash", address(hook));
        
        // Create metadata with both fields
        // Note: addToMetadata requires 32-byte padded data, so we use abi.encode
        // Start with reserved 32 bytes (empty)
        bytes memory metadata = abi.encodePacked(bytes32(0));
        // First create metadata with commitment
        metadata = JBMetadataResolver.addToMetadata(
            metadata,
            commitmentId,
            abi.encode(commitment)
        );
        // Then add nullifierHash to the existing metadata
        metadata = JBMetadataResolver.addToMetadata(
            metadata,
            nullifierHashId,
            abi.encode(nullifierHash)
        );
        
        beforePayRecordedContext.metadata = metadata;

        // Call beforePayRecordedWith
        (uint256 returnedWeight, JBPayHookSpecification[] memory hookSpecs) =
            hook.beforePayRecordedWith(beforePayRecordedContext);

        // Should return weight 0 (privacy mode)
        assertEq(returnedWeight, 0);
        // Should return hook specification
        assertEq(hookSpecs.length, 1);
        assertEq(address(hookSpecs[0].hook), address(hook));
        assertEq(hookSpecs[0].amount, 1 ether);
    }

    function test_beforePayRecordedWith_NormalMode_ReturnsContextWeight() public {
        // No commitment/nullifierHash in metadata (normal mode)
        beforePayRecordedContext.metadata = "";

        // Call beforePayRecordedWith
        (uint256 returnedWeight, JBPayHookSpecification[] memory hookSpecs) =
            hook.beforePayRecordedWith(beforePayRecordedContext);

        // Should return context.weight (normal mode - allows token minting)
        assertEq(returnedWeight, weight);
        // Should return empty hook specifications (no pay hook called)
        assertEq(hookSpecs.length, 0);
    }

    function test_beforePayRecordedWith_PartialMetadata_ReturnsContextWeight() public {
        // Only commitment, no nullifierHash (treated as normal mode)
        // IMPORTANT: getId uses address(this), so we need to use the hook's address
        bytes4 commitmentId = JBMetadataResolver.getId("commitment", address(hook));
        bytes memory metadata = JBMetadataResolver.addToMetadata(
            "",
            commitmentId,
            abi.encode(commitment)
        );
        beforePayRecordedContext.metadata = metadata;

        // Call beforePayRecordedWith
        (uint256 returnedWeight, JBPayHookSpecification[] memory hookSpecs) =
            hook.beforePayRecordedWith(beforePayRecordedContext);

        // Should return context.weight (normal mode - both required for privacy mode)
        assertEq(returnedWeight, weight);
        // Should return empty hook specifications
        assertEq(hookSpecs.length, 0);
    }

    function test_afterPayRecordedWith_StoresCommitment() public {
        // Mock controller call
        JBRuleset memory ruleset = JBRuleset({
            cycleNumber: 1,
            id: 1,
            basedOnId: 0,
            start: uint48(block.timestamp),
            duration: 10 days,
            weight: uint112(weight),
            weightCutPercent: 0,
            approvalHook: IJBRulesetApprovalHook(address(0)),
            metadata: 0
        });
        vm.mockCall(
            address(controller),
            abi.encodeWithSelector(IJBController.currentRulesetOf.selector, projectId),
            abi.encode(ruleset, JBRulesetMetadata({reservedPercent: 0, cashOutTaxRate: 0, baseCurrency: uint32(uint160(JBConstants.NATIVE_TOKEN)), pausePay: false, pauseCreditTransfers: false, allowOwnerMinting: false, allowSetCustomToken: false, allowTerminalMigration: false, allowSetTerminals: false, allowAddAccountingContext: false, allowAddPriceFeed: false, ownerMustSendPayouts: false, allowSetController: false, holdFees: false, useTotalSurplusForCashOuts: true, useDataHookForPay: false, useDataHookForCashOut: false, dataHook: address(0), metadata: 0}))
        );

        // Fund the multiTerminal address with ETH for the payable call
        vm.deal(address(multiTerminal), 10 ether);

        // Expect Deposit event (checking indexed fields only: projectId, commitment)
        vm.expectEmit(true, true, false, false);
        emit Deposit(projectId, commitment, 1 ether, JBConstants.NATIVE_TOKEN, 0);

        // Call afterPayRecordedWith from terminal (which has ETH)
        // Fund the multiTerminal address with ETH for the payable call
        vm.deal(address(multiTerminal), 10 ether);
        
        vm.prank(address(multiTerminal));
        hook.afterPayRecordedWith{value: 1 ether}(afterPayRecordedContext);

        // Check that commitment was stored
        assertEq(hook.getDepositCount(projectId), 1);
        assertTrue(hook.getMerkleRoot(projectId) != bytes32(0));
    }

    function test_afterPayRecordedWith_RevertsIfNotTerminal() public {
        // Call from non-terminal address (not using prank, so msg.sender is address(this))
        vm.expectRevert();
        hook.afterPayRecordedWith{value: 1 ether}(afterPayRecordedContext);
    }

    function test_withdraw_MintsTokens() public {
        // First, make a deposit
        JBRuleset memory ruleset = JBRuleset({
            cycleNumber: 1,
            id: 1,
            basedOnId: 0,
            start: uint48(block.timestamp),
            duration: 10 days,
            weight: uint112(weight),
            weightCutPercent: 0,
            approvalHook: IJBRulesetApprovalHook(address(0)),
            metadata: 0
        });
        vm.mockCall(
            address(controller),
            abi.encodeWithSelector(IJBController.currentRulesetOf.selector, projectId),
            abi.encode(ruleset, JBRulesetMetadata({reservedPercent: 0, cashOutTaxRate: 0, baseCurrency: uint32(uint160(JBConstants.NATIVE_TOKEN)), pausePay: false, pauseCreditTransfers: false, allowOwnerMinting: false, allowSetCustomToken: false, allowTerminalMigration: false, allowSetTerminals: false, allowAddAccountingContext: false, allowAddPriceFeed: false, ownerMustSendPayouts: false, allowSetController: false, holdFees: false, useTotalSurplusForCashOuts: true, useDataHookForPay: false, useDataHookForCashOut: false, dataHook: address(0), metadata: 0}))
        );

        // Fund the multiTerminal address with ETH for the payable call
        vm.deal(address(multiTerminal), 10 ether);

        // Fund the multiTerminal address with ETH for the payable call
        vm.deal(address(multiTerminal), 10 ether);

        vm.prank(address(multiTerminal));
        hook.afterPayRecordedWith{value: 1 ether}(afterPayRecordedContext);

        // Get the Merkle root
        bytes32 root = hook.getMerkleRoot(projectId);

        // Generate mock ZK proof (mock verifier will accept it)
        bytes memory proof = abi.encode("mock_proof");

        // Mock mintTokensOf
        vm.mockCall(
            address(controller),
            abi.encodeWithSelector(
                IJBController.mintTokensOf.selector,
                projectId,
                1 ether, // tokenCount = amount * weight / (10^18) = 1e18 * 1e18 / 1e18 = 1e18
                recipient,
                "",
                true
            ),
            abi.encode(1 ether) // Return the amount minted
        );

        // Expect Withdraw event (checking indexed fields: projectId, nullifierHash, and amount)
        vm.expectEmit(true, true, false, false);
        emit Withdraw(projectId, nullifierHash, recipient, 1 ether);

        // Call withdraw with ZK proof
        hook.withdraw(projectId, proof, root, nullifierHash, recipient);

        // Check that nullifier is marked as spent
        assertTrue(hook.isNullifierSpent(projectId, nullifierHash));
    }

    function test_withdraw_RevertsIfNullifierAlreadySpent() public {
        // First make a deposit and withdraw once
        JBRuleset memory ruleset = JBRuleset({
            cycleNumber: 1,
            id: 1,
            basedOnId: 0,
            start: uint48(block.timestamp),
            duration: 10 days,
            weight: uint112(weight),
            weightCutPercent: 0,
            approvalHook: IJBRulesetApprovalHook(address(0)),
            metadata: 0
        });
        vm.mockCall(
            address(controller),
            abi.encodeWithSelector(IJBController.currentRulesetOf.selector, projectId),
            abi.encode(ruleset, JBRulesetMetadata({reservedPercent: 0, cashOutTaxRate: 0, baseCurrency: uint32(uint160(JBConstants.NATIVE_TOKEN)), pausePay: false, pauseCreditTransfers: false, allowOwnerMinting: false, allowSetCustomToken: false, allowTerminalMigration: false, allowSetTerminals: false, allowAddAccountingContext: false, allowAddPriceFeed: false, ownerMustSendPayouts: false, allowSetController: false, holdFees: false, useTotalSurplusForCashOuts: true, useDataHookForPay: false, useDataHookForCashOut: false, dataHook: address(0), metadata: 0}))
        );

        // Fund the multiTerminal address with ETH for the payable call
        vm.deal(address(multiTerminal), 10 ether);

        vm.prank(address(multiTerminal));
        hook.afterPayRecordedWith{value: 1 ether}(afterPayRecordedContext);

        bytes32 root = hook.getMerkleRoot(projectId);
        bytes memory proof = abi.encode("mock_proof");

        vm.mockCall(
            address(controller),
            abi.encodeWithSelector(IJBController.mintTokensOf.selector, projectId, 1 ether, recipient, "", true),
            abi.encode(1 ether) // Return the amount minted
        );

        // First withdraw succeeds
        hook.withdraw(projectId, proof, root, nullifierHash, recipient);

        // Second withdraw with same nullifier should fail
        vm.expectRevert(JBPrivacyHook.JBPrivacyHook_NullifierAlreadySpent.selector);
        hook.withdraw(projectId, proof, root, nullifierHash, recipient);
    }

    function test_withdraw_RevertsIfInvalidZKProof() public {
        // Make a deposit first
        JBRuleset memory ruleset = JBRuleset({
            cycleNumber: 1,
            id: 1,
            basedOnId: 0,
            start: uint48(block.timestamp),
            duration: 10 days,
            weight: uint112(weight),
            weightCutPercent: 0,
            approvalHook: IJBRulesetApprovalHook(address(0)),
            metadata: 0
        });
        vm.mockCall(
            address(controller),
            abi.encodeWithSelector(IJBController.currentRulesetOf.selector, projectId),
            abi.encode(ruleset, JBRulesetMetadata({reservedPercent: 0, cashOutTaxRate: 0, baseCurrency: uint32(uint160(JBConstants.NATIVE_TOKEN)), pausePay: false, pauseCreditTransfers: false, allowOwnerMinting: false, allowSetCustomToken: false, allowTerminalMigration: false, allowSetTerminals: false, allowAddAccountingContext: false, allowAddPriceFeed: false, ownerMustSendPayouts: false, allowSetController: false, holdFees: false, useTotalSurplusForCashOuts: true, useDataHookForPay: false, useDataHookForCashOut: false, dataHook: address(0), metadata: 0}))
        );

        // Fund the multiTerminal address with ETH for the payable call
        vm.deal(address(multiTerminal), 10 ether);

        vm.prank(address(multiTerminal));
        hook.afterPayRecordedWith{value: 1 ether}(afterPayRecordedContext);

        bytes32 root = hook.getMerkleRoot(projectId);
        // Create invalid proof (mock verifier will reject it)
        bytes memory invalidProof = abi.encode("invalid_proof");
        
        // Set verifier to reject this proof
        verifier.setShouldVerify(false);

        vm.expectRevert(JBPrivacyHook.JBPrivacyHook_InvalidMerkleProof.selector);
        hook.withdraw(projectId, invalidProof, root, nullifierHash, recipient);
    }

    function test_supportsInterface() public view {
        assertTrue(hook.supportsInterface(type(IJBRulesetDataHook).interfaceId));
        assertTrue(hook.supportsInterface(type(IJBPayHook).interfaceId));
        assertTrue(hook.supportsInterface(type(IJBPrivacyHook).interfaceId));
        assertTrue(hook.supportsInterface(type(IJBPermissioned).interfaceId));
        assertTrue(hook.supportsInterface(type(IERC165).interfaceId));
    }

    function test_getMerkleRoot_ReturnsZeroForNewProject() public view {
        assertEq(hook.getMerkleRoot(999), bytes32(0));
    }

    function test_getDepositCount_ReturnsZeroForNewProject() public view {
        assertEq(hook.getDepositCount(999), 0);
    }

    function test_isNullifierSpent_ReturnsFalseForNewNullifier() public view {
        assertFalse(hook.isNullifierSpent(projectId, nullifierHash));
    }

    function test_afterPayRecordedWith_RevertsIfNoMetadata() public {
        // Call with empty metadata (shouldn't happen in normal mode, but safety check)
        JBAfterPayRecordedContext memory context = afterPayRecordedContext;
        context.hookMetadata = "";

        // Fund the multiTerminal address with ETH for the payable call
        vm.deal(address(multiTerminal), 10 ether);

        vm.prank(address(multiTerminal));
        vm.expectRevert();
        hook.afterPayRecordedWith{value: 1 ether}(context);
    }
}

/// @notice Mock verifier for testing
contract MockVerifier is IVerifier {
    bool public shouldVerify = true;

    function setShouldVerify(bool _shouldVerify) external {
        shouldVerify = _shouldVerify;
    }

    function verifyProof(bytes memory, uint256[6] memory) external view override returns (bool) {
        return shouldVerify;
    }
}
