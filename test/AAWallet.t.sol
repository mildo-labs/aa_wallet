// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {PackedUserOperation, IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {Execution, MODULE_TYPE_VALIDATOR, MODULE_TYPE_EXECUTOR} from "@openzeppelin/contracts/interfaces/draft-IERC7579.sol";
import {ERC4337Utils} from "@openzeppelin/contracts/account/utils/draft-ERC4337Utils.sol";
import {AAWallet} from "../src/AAWallet.sol";
import {AAWalletFactory} from "../src/AAWalletFactory.sol";
import {UserOpHelper} from "./helpers/UserOpHelper.sol";

contract AAWalletTest is UserOpHelper {
    address public ep;
    AAWalletFactory public factory;
    AAWallet public wallet;

    address public owner;
    uint256 public ownerKey;
    address payable public beneficiary;

    function setUp() public {
        ep = _deployEntryPoint();
        factory = new AAWalletFactory(IEntryPoint(ep));

        (owner, ownerKey) = makeAddrAndKey("owner");
        beneficiary = payable(makeAddr("beneficiary"));

        wallet = AAWallet(payable(factory.createAccount(owner, 0)));
        vm.deal(address(wallet), 10 ether);
    }

    // ==================== Initialization ====================

    function test_initialization() public view {
        assertEq(wallet.signer(), owner);
        assertEq(address(wallet.entryPoint()), address(ERC4337Utils.ENTRYPOINT_V08));
    }

    function test_cannotReinitialize() public {
        vm.expectRevert();
        wallet.initialize(address(0xdead));
    }

    function test_accountId() public view {
        assertEq(wallet.accountId(), "aawallet.aawallet.v1");
    }

    function test_receiveETH() public {
        uint256 balBefore = address(wallet).balance;
        vm.deal(address(this), 1 ether);
        (bool success,) = address(wallet).call{value: 1 ether}("");
        assertTrue(success);
        assertEq(address(wallet).balance, balBefore + 1 ether);
    }

    // ==================== Signature Validation ====================

    function test_validateUserOp_validSignature() public {
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), "");
        userOp = signUserOp(userOp, ownerKey, ep);
        bytes32 userOpHash = _getUserOpHash(userOp, ep);

        vm.prank(ENTRYPOINT);
        uint256 validationData = wallet.validateUserOp(userOp, userOpHash, 0);
        assertEq(validationData, ERC4337Utils.SIG_VALIDATION_SUCCESS);
    }

    function test_validateUserOp_invalidSignature() public {
        (, uint256 wrongKey) = makeAddrAndKey("wrong");
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), "");
        userOp = signUserOp(userOp, wrongKey, ep);
        bytes32 userOpHash = _getUserOpHash(userOp, ep);

        vm.prank(ENTRYPOINT);
        uint256 validationData = wallet.validateUserOp(userOp, userOpHash, 0);
        assertEq(validationData, ERC4337Utils.SIG_VALIDATION_FAILED);
    }

    function test_validateUserOp_onlyEntryPoint() public {
        PackedUserOperation memory userOp = buildUserOp(address(wallet), 0, "");
        vm.expectRevert();
        wallet.validateUserOp(userOp, bytes32(0), 0);
    }

    // ==================== Execution via EntryPoint ====================

    function test_execute_singleETHTransfer() public {
        address recipient = makeAddr("recipient");

        bytes memory execCalldata = _encodeExecuteSingle(recipient, 1 ether, "");
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), execCalldata);
        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        assertEq(recipient.balance, 1 ether);
    }

    function test_execute_batchCalls() public {
        address recipient1 = makeAddr("recipient1");
        address recipient2 = makeAddr("recipient2");

        Execution[] memory executions = new Execution[](2);
        executions[0] = Execution({target: recipient1, value: 0.5 ether, callData: ""});
        executions[1] = Execution({target: recipient2, value: 0.3 ether, callData: ""});

        bytes memory execCalldata = _encodeExecuteBatch(executions);
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), execCalldata);
        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        assertEq(recipient1.balance, 0.5 ether);
        assertEq(recipient2.balance, 0.3 ether);
    }

    function test_execute_onlyEntryPointOrSelf() public {
        vm.expectRevert();
        wallet.execute(_singleMode(), abi.encodePacked(address(0xdead), uint256(0)));
    }

    // ==================== UUPS Upgrade ====================

    function test_upgrade_viaSelf() public {
        AAWallet newImpl = new AAWallet();
        bytes memory upgradeCall = abi.encodeWithSignature("upgradeToAndCall(address,bytes)", address(newImpl), "");

        bytes memory execCalldata = _encodeExecuteSingle(address(wallet), 0, upgradeCall);
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), execCalldata);
        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        // Wallet still works after upgrade
        assertEq(wallet.signer(), owner);
    }

    function test_upgrade_unauthorized() public {
        AAWallet newImpl = new AAWallet();
        vm.expectRevert();
        wallet.upgradeToAndCall(address(newImpl), "");
    }

    // ==================== 2D Nonce ====================

    function test_nonceManagement() public view {
        uint256 nonce0 = wallet.getNonce();
        assertEq(nonce0, 0);

        uint256 nonce1 = wallet.getNonce(1);
        assertEq(nonce1, uint256(1) << 64);
    }
}
