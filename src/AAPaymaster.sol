// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IPaymaster, IEntryPoint, PackedUserOperation} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {ERC4337Utils} from "@openzeppelin/contracts/account/utils/draft-ERC4337Utils.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title AAPaymaster
/// @notice Verifying Paymaster that sponsors gas via off-chain EIP-712 signatures.
/// @dev An off-chain service signs each UserOp's hash to authorize gas sponsorship.
///      The on-chain paymaster recovers the signer in validatePaymasterUserOp and checks
///      it matches the configured verifyingSigner.
///
///      paymasterAndData layout (after the first 52 bytes handled by EntryPoint):
///        [0:6]   — validUntil  (uint48, 0 = infinite)
///        [6:12]  — validAfter  (uint48, 0 = immediate)
///        [12:]   — ECDSA signature (65 bytes, r+s+v)
contract AAPaymaster is IPaymaster, EIP712, Ownable {
    IEntryPoint public immutable entryPoint;
    address public verifyingSigner;

    bytes32 private constant _PACKED_USER_OP_TYPEHASH = keccak256(
        "PackedUserOperation(address sender,uint256 nonce,bytes initCode,bytes callData,bytes32 accountGasLimits,uint256 preVerificationGas,bytes32 gasFees,uint48 validUntil,uint48 validAfter)"
    );

    error PaymasterUnauthorized(address sender);
    error PaymasterInvalidSigner(address signer);

    event VerifyingSignerChanged(address indexed oldSigner, address indexed newSigner);

    modifier onlyEntryPoint() {
        if (msg.sender != address(entryPoint)) revert PaymasterUnauthorized(msg.sender);
        _;
    }

    constructor(
        IEntryPoint _entryPoint,
        address _verifyingSigner,
        address _owner
    ) EIP712("AAPaymaster", "1") Ownable(_owner) {
        if (_verifyingSigner == address(0)) revert PaymasterInvalidSigner(address(0));
        entryPoint = _entryPoint;
        verifyingSigner = _verifyingSigner;
    }

    /// @inheritdoc IPaymaster
    function validatePaymasterUserOp(
        PackedUserOperation calldata userOp,
        bytes32 /*userOpHash*/,
        uint256 /*maxCost*/
    ) external view onlyEntryPoint returns (bytes memory context, uint256 validationData) {
        bytes calldata paymasterData = userOp.paymasterAndData[52:];

        uint48 validUntil = uint48(bytes6(paymasterData[0:6]));
        uint48 validAfter = uint48(bytes6(paymasterData[6:12]));
        bytes calldata signature = paymasterData[12:];

        bytes32 hash = getHash(userOp, validUntil, validAfter);
        address recovered = ECDSA.recover(MessageHashUtils.toTypedDataHash(_domainSeparatorV4(), hash), signature);

        bool sigSuccess = recovered == verifyingSigner;
        return ("", ERC4337Utils.packValidationData(sigSuccess, validAfter, validUntil));
    }

    /// @inheritdoc IPaymaster
    function postOp(PostOpMode, bytes calldata, uint256, uint256) external onlyEntryPoint {}

    /// @notice Computes the EIP-712 hash that the off-chain service must sign.
    /// @dev Excludes paymasterAndData from hashing to avoid circular dependency.
    function getHash(
        PackedUserOperation calldata userOp,
        uint48 validUntil,
        uint48 validAfter
    ) public pure returns (bytes32) {
        return keccak256(
            abi.encode(
                _PACKED_USER_OP_TYPEHASH,
                userOp.sender,
                userOp.nonce,
                keccak256(userOp.initCode),
                keccak256(userOp.callData),
                userOp.accountGasLimits,
                userOp.preVerificationGas,
                userOp.gasFees,
                validUntil,
                validAfter
            )
        );
    }

    // --- Admin functions ---

    /// @notice Rotates the verifying signer key.
    function setVerifyingSigner(address newSigner) external onlyOwner {
        if (newSigner == address(0)) revert PaymasterInvalidSigner(address(0));
        emit VerifyingSignerChanged(verifyingSigner, newSigner);
        verifyingSigner = newSigner;
    }

    /// @notice Deposits ETH into the EntryPoint on behalf of this paymaster.
    function deposit() external payable {
        entryPoint.depositTo{value: msg.value}(address(this));
    }

    /// @notice Stakes this paymaster on the EntryPoint.
    function addStake(uint32 unstakeDelaySec) external payable onlyOwner {
        entryPoint.addStake{value: msg.value}(unstakeDelaySec);
    }

    /// @notice Withdraws deposited ETH from the EntryPoint.
    function withdrawTo(address payable to, uint256 amount) external onlyOwner {
        entryPoint.withdrawTo(to, amount);
    }

    /// @notice Unlocks staked ETH on the EntryPoint.
    function unlockStake() external onlyOwner {
        entryPoint.unlockStake();
    }

    /// @notice Withdraws unlocked staked ETH from the EntryPoint.
    function withdrawStake(address payable to) external onlyOwner {
        entryPoint.withdrawStake(to);
    }
}
