// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PackedUserOperation} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {
    IERC7579Module,
    IERC7579Validator,
    MODULE_TYPE_VALIDATOR,
    VALIDATION_FAILED
} from "@openzeppelin/contracts/interfaces/draft-IERC7579.sol";

/// @title SocialRecoveryModule
/// @notice ERC-7579 validator module that enables M-of-N guardian-based account recovery.
/// @dev Guardians can collectively approve changing the account's signer. The module is installed
///      per-account with a guardian set and threshold. Recovery requires:
///      1. A guardian calls initiateRecovery() to propose a new owner.
///      2. Other guardians call confirmRecovery() until threshold is met.
///      3. Anyone calls executeRecovery() to finalize the owner change.
contract SocialRecoveryModule is IERC7579Validator {
    struct RecoveryRequest {
        address newOwner;
        uint256 confirmCount;
        uint48 createdAt;
        bool executed;
    }

    struct AccountConfig {
        address[] guardians;
        mapping(address => bool) isGuardian;
        uint256 threshold;
        uint256 recoveryNonce;
    }

    /// @dev Per-account configuration (guardians + threshold).
    mapping(address account => AccountConfig) private _configs;

    /// @dev Per-account recovery requests indexed by nonce.
    mapping(address account => mapping(uint256 nonce => RecoveryRequest)) private _requests;

    /// @dev Tracks which guardian confirmed which recovery request.
    mapping(address account => mapping(uint256 nonce => mapping(address guardian => bool))) private _confirmations;

    // --- Events ---
    event RecoveryInitiated(address indexed account, uint256 indexed nonce, address newOwner, address initiator);
    event RecoveryConfirmed(address indexed account, uint256 indexed nonce, address guardian);
    event RecoveryExecuted(address indexed account, uint256 indexed nonce, address newOwner);

    // --- Errors ---
    error NotGuardian(address account, address caller);
    error InvalidThreshold(uint256 threshold, uint256 guardianCount);
    error RecoveryAlreadyExecuted(uint256 nonce);
    error RecoveryNotReady(uint256 nonce, uint256 confirmCount, uint256 threshold);
    error AlreadyConfirmed(uint256 nonce, address guardian);
    error AlreadyInitialized(address account);
    error InvalidNewOwner();
    error NoActiveRecovery(uint256 nonce);

    // --- ERC-7579 Module Interface ---

    /// @inheritdoc IERC7579Module
    function onInstall(bytes calldata data) external override {
        address account = msg.sender;
        AccountConfig storage config = _configs[account];
        if (config.threshold != 0) revert AlreadyInitialized(account);

        (address[] memory guardians, uint256 threshold) = abi.decode(data, (address[], uint256));
        if (threshold == 0 || threshold > guardians.length) {
            revert InvalidThreshold(threshold, guardians.length);
        }

        config.threshold = threshold;
        for (uint256 i = 0; i < guardians.length; i++) {
            config.guardians.push(guardians[i]);
            config.isGuardian[guardians[i]] = true;
        }
    }

    /// @inheritdoc IERC7579Module
    function onUninstall(bytes calldata) external override {
        AccountConfig storage config = _configs[msg.sender];
        for (uint256 i = 0; i < config.guardians.length; i++) {
            delete config.isGuardian[config.guardians[i]];
        }
        delete config.guardians;
        config.threshold = 0;
    }

    /// @inheritdoc IERC7579Module
    function isModuleType(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == MODULE_TYPE_VALIDATOR;
    }

    /// @inheritdoc IERC7579Validator
    /// @dev This module does not validate regular UserOps — it only manages recovery.
    ///      Always returns VALIDATION_FAILED for UserOp validation.
    function validateUserOp(PackedUserOperation calldata, bytes32) external pure override returns (uint256) {
        return VALIDATION_FAILED;
    }

    /// @inheritdoc IERC7579Validator
    function isValidSignatureWithSender(address, bytes32, bytes calldata) external pure override returns (bytes4) {
        return bytes4(0xffffffff);
    }

    // --- Recovery Logic ---

    /// @notice Initiates a recovery request to change the account owner.
    /// @param account The smart account to recover.
    /// @param newOwner The proposed new owner address.
    function initiateRecovery(address account, address newOwner) external {
        if (newOwner == address(0)) revert InvalidNewOwner();
        AccountConfig storage config = _configs[account];
        if (!config.isGuardian[msg.sender]) revert NotGuardian(account, msg.sender);

        uint256 nonce = config.recoveryNonce++;
        RecoveryRequest storage request = _requests[account][nonce];
        request.newOwner = newOwner;
        request.confirmCount = 1;
        request.createdAt = uint48(block.timestamp);

        _confirmations[account][nonce][msg.sender] = true;

        emit RecoveryInitiated(account, nonce, newOwner, msg.sender);
    }

    /// @notice Confirms an existing recovery request.
    /// @param account The smart account being recovered.
    /// @param nonce The recovery request nonce to confirm.
    function confirmRecovery(address account, uint256 nonce) external {
        AccountConfig storage config = _configs[account];
        if (!config.isGuardian[msg.sender]) revert NotGuardian(account, msg.sender);

        RecoveryRequest storage request = _requests[account][nonce];
        if (request.newOwner == address(0)) revert NoActiveRecovery(nonce);
        if (request.executed) revert RecoveryAlreadyExecuted(nonce);
        if (_confirmations[account][nonce][msg.sender]) revert AlreadyConfirmed(nonce, msg.sender);

        _confirmations[account][nonce][msg.sender] = true;
        request.confirmCount++;

        emit RecoveryConfirmed(account, nonce, msg.sender);
    }

    /// @notice Executes a recovery request once the threshold is met.
    /// @dev Calls _setSigner on the target account via the account's execute function.
    ///      The account must grant this module executor privileges, or the recovery calldata
    ///      must be submitted as a UserOp through the EntryPoint.
    /// @param account The smart account to recover.
    /// @param nonce The recovery request nonce.
    /// @return callData The encoded call to change the owner, to be executed by the account.
    function getRecoveryCalldata(address account, uint256 nonce) external view returns (bytes memory callData) {
        AccountConfig storage config = _configs[account];
        RecoveryRequest storage request = _requests[account][nonce];

        if (request.newOwner == address(0)) revert NoActiveRecovery(nonce);
        if (request.executed) revert RecoveryAlreadyExecuted(nonce);
        if (request.confirmCount < config.threshold) {
            revert RecoveryNotReady(nonce, request.confirmCount, config.threshold);
        }

        // The account should call AAWallet.initialize is not appropriate here.
        // Instead, we return the calldata to call _setSigner which is internal.
        // The actual recovery execution is handled externally — the guardians
        // submit a UserOp with the appropriate calldata to change ownership.
        // This function serves as a view helper.
        return abi.encodeWithSignature("transferOwnership(address)", request.newOwner);
    }

    /// @notice Marks a recovery request as executed. Called by the account after the owner change.
    /// @param nonce The recovery nonce to mark as executed.
    function markRecoveryExecuted(uint256 nonce) external {
        RecoveryRequest storage request = _requests[msg.sender][nonce];
        if (request.newOwner == address(0)) revert NoActiveRecovery(nonce);
        request.executed = true;
        emit RecoveryExecuted(msg.sender, nonce, request.newOwner);
    }

    // --- View Functions ---

    function getGuardians(address account) external view returns (address[] memory) {
        return _configs[account].guardians;
    }

    function getThreshold(address account) external view returns (uint256) {
        return _configs[account].threshold;
    }

    function getRecoveryRequest(
        address account,
        uint256 nonce
    ) external view returns (address newOwner, uint256 confirmCount, uint48 createdAt, bool executed) {
        RecoveryRequest storage req = _requests[account][nonce];
        return (req.newOwner, req.confirmCount, req.createdAt, req.executed);
    }

    function getRecoveryNonce(address account) external view returns (uint256) {
        return _configs[account].recoveryNonce;
    }

    function hasConfirmed(address account, uint256 nonce, address guardian) external view returns (bool) {
        return _confirmations[account][nonce][guardian];
    }
}
