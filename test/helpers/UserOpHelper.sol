// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {PackedUserOperation} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {ERC4337Utils} from "@openzeppelin/contracts/account/utils/draft-ERC4337Utils.sol";
import {Execution} from "@openzeppelin/contracts/interfaces/draft-IERC7579.sol";
import {ERC7579Utils, Mode, ModeSelector, ModePayload} from "@openzeppelin/contracts/account/utils/draft-ERC7579Utils.sol";
import {EntryPointDeployer} from "./EntryPointArtifact.sol";

/// @dev Helper contract for building and signing PackedUserOperations in tests.
abstract contract UserOpHelper is Test {
    /// @dev The canonical EntryPoint v0.8 address used by OZ's Account.sol.
    address internal constant ENTRYPOINT = 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108;

    /// @dev Deploys the eth-infinitism EntryPoint at the canonical v0.8 address
    ///      so that OZ's Account.entryPoint() returns a working contract.
    ///      Uses direct deployment + vm.etch to avoid Foundry artifact resolution issues.
    ///      Also patches the SenderCreator so it recognizes the canonical EntryPoint.
    function _deployEntryPoint() internal returns (address) {
        EntryPointDeployer deployer = new EntryPointDeployer();
        address deployed = deployer.deployed();
        address sc = deployer.senderCreator();

        // Copy EntryPoint runtime bytecode (includes immutables) to canonical address.
        // EIP712._domainSeparatorV4() will recompute the domain separator with the new address.
        vm.etch(ENTRYPOINT, deployed.code);

        // Patch the SenderCreator's immutable `entryPoint` reference.
        // The SenderCreator stores msg.sender (old EntryPoint address) as an immutable.
        // We need to replace it with the canonical address so createSender() works.
        bytes memory scCode = sc.code;
        bytes20 oldAddr = bytes20(deployed);
        bytes20 newAddr = bytes20(ENTRYPOINT);
        for (uint256 i = 0; i <= scCode.length - 20; i++) {
            bool found = true;
            for (uint256 j = 0; j < 20; j++) {
                if (scCode[i + j] != oldAddr[j]) {
                    found = false;
                    break;
                }
            }
            if (found) {
                for (uint256 j = 0; j < 20; j++) {
                    scCode[i + j] = newAddr[j];
                }
            }
        }
        vm.etch(sc, scCode);

        return ENTRYPOINT;
    }
    /// @dev Builds a minimal PackedUserOperation with sensible gas defaults.
    function buildUserOp(
        address sender,
        uint256 nonce,
        bytes memory callData
    ) internal pure returns (PackedUserOperation memory) {
        return PackedUserOperation({
            sender: sender,
            nonce: nonce,
            initCode: "",
            callData: callData,
            accountGasLimits: packGasLimits(2_000_000, 2_000_000),
            preVerificationGas: 200_000,
            gasFees: packGasFees(1 gwei, 10 gwei),
            paymasterAndData: "",
            signature: ""
        });
    }

    /// @dev Builds a UserOp with initCode for first-time account deployment.
    function buildUserOpWithInitCode(
        address sender,
        uint256 nonce,
        bytes memory callData,
        bytes memory initCode
    ) internal pure returns (PackedUserOperation memory) {
        PackedUserOperation memory userOp = buildUserOp(sender, nonce, callData);
        userOp.initCode = initCode;
        userOp.accountGasLimits = packGasLimits(3_000_000, 2_000_000);
        return userOp;
    }

    /// @dev Signs a PackedUserOperation with the given private key using the EntryPoint's getUserOpHash.
    function signUserOp(
        PackedUserOperation memory userOp,
        uint256 signerKey,
        address entryPointAddr
    ) internal view returns (PackedUserOperation memory) {
        // EntryPoint v0.8 returns an EIP-712 hash from getUserOpHash — sign it directly.
        bytes32 userOpHash = _getUserOpHash(userOp, entryPointAddr);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);
        return userOp;
    }

    /// @dev Calls entryPoint.getUserOpHash via low-level call to avoid type conflicts between
    ///      OZ's PackedUserOperation and account-abstraction's PackedUserOperation.
    function _getUserOpHash(
        PackedUserOperation memory userOp,
        address entryPointAddr
    ) internal view returns (bytes32) {
        bytes memory encoded = abi.encodeWithSignature(
            "getUserOpHash((address,uint256,bytes,bytes,bytes32,uint256,bytes32,bytes,bytes))",
            userOp
        );
        (bool success, bytes memory result) = entryPointAddr.staticcall(encoded);
        require(success, "getUserOpHash failed");
        return abi.decode(result, (bytes32));
    }

    /// @dev Calls entryPoint.handleOps via low-level call.
    function _handleOps(
        PackedUserOperation[] memory ops,
        address payable beneficiary,
        address entryPointAddr
    ) internal {
        bytes memory encoded = abi.encodeWithSignature(
            "handleOps((address,uint256,bytes,bytes,bytes32,uint256,bytes32,bytes,bytes)[],address)",
            ops,
            beneficiary
        );
        (bool success, bytes memory result) = entryPointAddr.call(encoded);
        if (!success) {
            // Bubble up the revert reason
            assembly {
                revert(add(result, 32), mload(result))
            }
        }
    }

    /// @dev Packs verificationGasLimit and callGasLimit into bytes32 accountGasLimits.
    function packGasLimits(
        uint128 verificationGasLimit,
        uint128 callGasLimit
    ) internal pure returns (bytes32) {
        return bytes32(uint256(verificationGasLimit) << 128 | uint256(callGasLimit));
    }

    /// @dev Packs maxPriorityFeePerGas and maxFeePerGas into bytes32 gasFees.
    function packGasFees(
        uint128 maxPriorityFeePerGas,
        uint128 maxFeePerGas
    ) internal pure returns (bytes32) {
        return bytes32(uint256(maxPriorityFeePerGas) << 128 | uint256(maxFeePerGas));
    }

    // ==================== ERC-7579 Execution Encoding Helpers ====================

    bytes32 internal constant SINGLE_DEFAULT_MODE = bytes32(0);

    /// @dev Returns the default single-call mode (CALLTYPE_SINGLE + EXECTYPE_DEFAULT).
    function _singleMode() internal pure returns (bytes32) {
        return bytes32(Mode.unwrap(ERC7579Utils.encodeMode(
            ERC7579Utils.CALLTYPE_SINGLE,
            ERC7579Utils.EXECTYPE_DEFAULT,
            ModeSelector.wrap(bytes4(0)),
            ModePayload.wrap(bytes22(0))
        )));
    }

    /// @dev Returns the batch-call mode (CALLTYPE_BATCH + EXECTYPE_DEFAULT).
    function _batchMode() internal pure returns (bytes32) {
        return bytes32(Mode.unwrap(ERC7579Utils.encodeMode(
            ERC7579Utils.CALLTYPE_BATCH,
            ERC7579Utils.EXECTYPE_DEFAULT,
            ModeSelector.wrap(bytes4(0)),
            ModePayload.wrap(bytes22(0))
        )));
    }

    /// @dev Builds callData for wallet.execute() with a single call.
    function _encodeExecuteSingle(
        address target,
        uint256 value,
        bytes memory data
    ) internal pure returns (bytes memory) {
        return abi.encodeWithSignature(
            "execute(bytes32,bytes)",
            _singleMode(),
            abi.encodePacked(target, value, data)
        );
    }

    /// @dev Builds callData for wallet.execute() with a batch of calls.
    function _encodeExecuteBatch(Execution[] memory executions) internal pure returns (bytes memory) {
        return abi.encodeWithSignature(
            "execute(bytes32,bytes)",
            _batchMode(),
            abi.encode(executions)
        );
    }
}
