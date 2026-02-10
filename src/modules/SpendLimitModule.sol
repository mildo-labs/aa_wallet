// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PackedUserOperation} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {
    IERC7579Module,
    IERC7579Validator,
    MODULE_TYPE_VALIDATOR,
    VALIDATION_SUCCESS,
    VALIDATION_FAILED
} from "@openzeppelin/contracts/interfaces/draft-IERC7579.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

/// @title SpendLimitModule
/// @notice ERC-7579 validator module that enforces per-token spending limits with periodic resets.
/// @dev When installed, the account configures spending limits per token (address(0) for native ETH).
///      UserOps validated through this module are checked against the configured limits.
///      The module validates UserOps by checking the signature and then decoding the callData
///      to verify the transfer amount is within limits.
contract SpendLimitModule is IERC7579Validator {
    struct SpendLimit {
        uint256 limit;
        uint256 spent;
        uint48 resetTime;
        uint48 period;
    }

    /// @dev Per-account, per-token spend limits.
    mapping(address account => mapping(address token => SpendLimit)) private _limits;

    /// @dev Per-account signer authorized to use spend-limited operations.
    mapping(address account => address) private _signers;

    // --- Events ---
    event SpendLimitSet(address indexed account, address indexed token, uint256 limit, uint48 period);
    event SpendLimitUsed(address indexed account, address indexed token, uint256 amount, uint256 remaining);

    // --- Errors ---
    error SpendLimitExceeded(address token, uint256 requested, uint256 remaining);
    error InvalidSpendLimit();
    error NotInitialized(address account);

    // --- ERC-7579 Module Interface ---

    /// @inheritdoc IERC7579Module
    /// @dev data = abi.encode(signer, tokens[], limits[], periods[])
    function onInstall(bytes calldata data) external override {
        (address signer, address[] memory tokens, uint256[] memory limits, uint48[] memory periods) =
            abi.decode(data, (address, address[], uint256[], uint48[]));

        _signers[msg.sender] = signer;

        for (uint256 i = 0; i < tokens.length; i++) {
            if (limits[i] == 0 || periods[i] == 0) revert InvalidSpendLimit();
            _limits[msg.sender][tokens[i]] = SpendLimit({
                limit: limits[i],
                spent: 0,
                resetTime: uint48(block.timestamp) + periods[i],
                period: periods[i]
            });
            emit SpendLimitSet(msg.sender, tokens[i], limits[i], periods[i]);
        }
    }

    /// @inheritdoc IERC7579Module
    function onUninstall(bytes calldata data) external override {
        address[] memory tokens = abi.decode(data, (address[]));
        for (uint256 i = 0; i < tokens.length; i++) {
            delete _limits[msg.sender][tokens[i]];
        }
        delete _signers[msg.sender];
    }

    /// @inheritdoc IERC7579Module
    function isModuleType(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == MODULE_TYPE_VALIDATOR;
    }

    /// @inheritdoc IERC7579Validator
    /// @dev Validates the UserOp signature against the configured signer,
    ///      then checks callData for transfer amounts against spend limits.
    function validateUserOp(
        PackedUserOperation calldata userOp,
        bytes32 userOpHash
    ) external override returns (uint256) {
        address account = userOp.sender;
        address signer = _signers[account];
        if (signer == address(0)) return VALIDATION_FAILED;

        // Validate signature
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(userOpHash, userOp.signature);
        if (err != ECDSA.RecoverError.NoError || recovered != signer) {
            return VALIDATION_FAILED;
        }

        // Decode callData to check spend limits.
        // Expected format: execute(bytes32 mode, bytes executionCalldata)
        // For single calls, executionCalldata = abi.encodePacked(target, value, data)
        if (userOp.callData.length >= 4 + 32 + 32) {
            // Skip the function selector (4 bytes) + mode (32 bytes)
            // The executionCalldata is ABI-encoded at offset, we check the value in single-call format
            _checkSpendLimits(account, userOp.callData);
        }

        return VALIDATION_SUCCESS;
    }

    /// @inheritdoc IERC7579Validator
    function isValidSignatureWithSender(address, bytes32, bytes calldata) external pure override returns (bytes4) {
        return bytes4(0xffffffff);
    }

    // --- Spend Limit Logic ---

    /// @notice Checks if the spend is within limits. Reverts if exceeded.
    /// @dev Parses the execute callData to extract transfer value/amount.
    function _checkSpendLimits(address account, bytes calldata callData) internal {
        // We only check single-call execution mode for simplicity.
        // callData ABI layout for execute(bytes32 mode, bytes executionCalldata):
        //   [0:4]     selector
        //   [4:36]    mode (bytes32)
        //   [36:68]   offset to bytes param (relative to position 4)
        //   [4+offset : 4+offset+32] = length of bytes data
        //   [4+offset+32 : ...] = bytes data (executionCalldata)
        // For single call executionCalldata: target(20) + value(32) + innerCallData(...)
        if (callData.length < 4 + 32 + 32 + 32 + 20 + 32) return;

        // Decode ABI-encoded bytes parameter
        uint256 offset = uint256(bytes32(callData[36:68]));
        uint256 dataStart = 4 + offset;
        if (callData.length < dataStart + 32) return;
        uint256 length = uint256(bytes32(callData[dataStart:dataStart + 32]));
        if (length < 52) return; // target(20) + value(32)
        if (callData.length < dataStart + 32 + length) return;

        bytes calldata execData = callData[dataStart + 32:dataStart + 32 + length];
        address target = address(bytes20(execData[0:20]));
        uint256 value = uint256(bytes32(execData[20:52]));

        // Check native ETH transfer
        if (value > 0) {
            _useAllowance(account, address(0), value);
        }

        // Check ERC-20 transfer(address,uint256)
        if (execData.length >= 52 + 4 + 64) {
            bytes4 selector = bytes4(execData[52:56]);
            if (selector == bytes4(0xa9059cbb)) {
                // transfer(address,uint256)
                uint256 amount = uint256(bytes32(execData[88:120]));
                _useAllowance(account, target, amount);
            }
        }
    }

    /// @dev Deducts amount from the account's allowance for the given token.
    function _useAllowance(address account, address token, uint256 amount) internal {
        SpendLimit storage limit = _limits[account][token];
        if (limit.limit == 0) return; // No limit configured for this token

        // Reset period if expired
        if (block.timestamp >= limit.resetTime) {
            limit.spent = 0;
            limit.resetTime = uint48(block.timestamp) + limit.period;
        }

        uint256 remaining = limit.limit - limit.spent;
        if (amount > remaining) {
            revert SpendLimitExceeded(token, amount, remaining);
        }

        limit.spent += amount;
        emit SpendLimitUsed(account, token, amount, limit.limit - limit.spent);
    }

    // --- View Functions ---

    function getSpendLimit(
        address account,
        address token
    ) external view returns (uint256 limit, uint256 spent, uint48 resetTime, uint48 period) {
        SpendLimit storage s = _limits[account][token];
        return (s.limit, s.spent, s.resetTime, s.period);
    }

    function getSigner(address account) external view returns (address) {
        return _signers[account];
    }
}
