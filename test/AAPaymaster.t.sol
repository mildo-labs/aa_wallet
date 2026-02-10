// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PackedUserOperation, IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {AAWallet} from "../src/AAWallet.sol";
import {AAWalletFactory} from "../src/AAWalletFactory.sol";
import {AAPaymaster} from "../src/AAPaymaster.sol";
import {UserOpHelper} from "./helpers/UserOpHelper.sol";

contract AAPaymasterTest is UserOpHelper {
    address public ep;
    AAWalletFactory public factory;
    AAWallet public wallet;
    AAPaymaster public paymaster;

    address public owner;
    uint256 public ownerKey;
    address public paymasterSigner;
    uint256 public paymasterSignerKey;
    address public paymasterOwner;
    address payable public beneficiary;

    function setUp() public {
        ep = _deployEntryPoint();
        factory = new AAWalletFactory(IEntryPoint(ep));

        (owner, ownerKey) = makeAddrAndKey("owner");
        (paymasterSigner, paymasterSignerKey) = makeAddrAndKey("paymasterSigner");
        paymasterOwner = makeAddr("paymasterOwner");
        beneficiary = payable(makeAddr("beneficiary"));

        wallet = AAWallet(payable(factory.createAccount(owner, 0)));

        paymaster = new AAPaymaster(
            IEntryPoint(ep),
            paymasterSigner,
            paymasterOwner
        );

        vm.deal(address(wallet), 5 ether);
        vm.deal(address(paymaster), 10 ether);
        vm.deal(paymasterOwner, 2 ether);
        paymaster.deposit{value: 5 ether}();
        vm.prank(paymasterOwner);
        paymaster.addStake{value: 1 ether}(86400);
    }

    // ==================== Hash Computation ====================

    function test_getHash_deterministic() public view {
        PackedUserOperation memory userOp = buildUserOp(address(wallet), 0, "");
        bytes32 hash1 = paymaster.getHash(userOp, 0, 0);
        bytes32 hash2 = paymaster.getHash(userOp, 0, 0);
        assertEq(hash1, hash2);
    }

    function test_getHash_differsWithTimestamps() public view {
        PackedUserOperation memory userOp = buildUserOp(address(wallet), 0, "");
        bytes32 hash1 = paymaster.getHash(userOp, 0, 0);
        bytes32 hash2 = paymaster.getHash(userOp, 100, 0);
        assertTrue(hash1 != hash2);
    }

    // ==================== Admin Functions ====================

    function test_setVerifyingSigner() public {
        address newSigner = makeAddr("newSigner");
        vm.prank(paymasterOwner);
        paymaster.setVerifyingSigner(newSigner);
        assertEq(paymaster.verifyingSigner(), newSigner);
    }

    function test_setVerifyingSigner_onlyOwner() public {
        vm.expectRevert();
        paymaster.setVerifyingSigner(makeAddr("newSigner"));
    }

    function test_setVerifyingSigner_rejectsZero() public {
        vm.prank(paymasterOwner);
        vm.expectRevert();
        paymaster.setVerifyingSigner(address(0));
    }

    function test_withdrawTo() public {
        address payable recipient = payable(makeAddr("withdraw_recipient"));
        vm.prank(paymasterOwner);
        paymaster.withdrawTo(recipient, 1 ether);
    }

    // ==================== Sponsored UserOp E2E ====================

    function test_sponsoredUserOp() public {
        address recipient = makeAddr("recipient");

        bytes memory execCalldata = _encodeExecuteSingle(recipient, 0.1 ether, "");
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), execCalldata);

        uint48 validUntil = 0;
        uint48 validAfter = 0;

        bytes32 paymasterHash = paymaster.getHash(userOp, validUntil, validAfter);
        bytes32 digest = MessageHashUtils.toTypedDataHash(_getPaymasterDomainSeparator(), paymasterHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(paymasterSignerKey, digest);
        bytes memory paymasterSignature = abi.encodePacked(r, s, v);

        userOp.paymasterAndData = abi.encodePacked(
            address(paymaster),
            uint128(500_000),
            uint128(100_000),
            bytes6(validUntil),
            bytes6(validAfter),
            paymasterSignature
        );

        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        assertEq(recipient.balance, 0.1 ether);
    }

    // ==================== Internal Helpers ====================

    function _getPaymasterDomainSeparator() internal view returns (bytes32) {
        return keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("AAPaymaster"),
                keccak256("1"),
                block.chainid,
                address(paymaster)
            )
        );
    }
}
