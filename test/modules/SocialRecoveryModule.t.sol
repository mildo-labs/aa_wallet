// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PackedUserOperation, IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {MODULE_TYPE_VALIDATOR} from "@openzeppelin/contracts/interfaces/draft-IERC7579.sol";
import {AAWallet} from "../../src/AAWallet.sol";
import {AAWalletFactory} from "../../src/AAWalletFactory.sol";
import {SocialRecoveryModule} from "../../src/modules/SocialRecoveryModule.sol";
import {UserOpHelper} from "../helpers/UserOpHelper.sol";

contract SocialRecoveryModuleTest is UserOpHelper {
    address public ep;
    AAWalletFactory public factory;
    AAWallet public wallet;
    SocialRecoveryModule public recoveryModule;

    address public owner;
    uint256 public ownerKey;
    address public guardian1;
    address public guardian2;
    address public guardian3;
    address payable public beneficiary;

    function setUp() public {
        ep = _deployEntryPoint();
        factory = new AAWalletFactory(IEntryPoint(ep));
        (owner, ownerKey) = makeAddrAndKey("owner");
        beneficiary = payable(makeAddr("beneficiary"));

        wallet = AAWallet(payable(factory.createAccount(owner, 0)));
        vm.deal(address(wallet), 10 ether);

        recoveryModule = new SocialRecoveryModule();
        guardian1 = makeAddr("guardian1");
        guardian2 = makeAddr("guardian2");
        guardian3 = makeAddr("guardian3");

        _installRecoveryModule();
    }

    function _installRecoveryModule() internal {
        address[] memory guardians = new address[](3);
        guardians[0] = guardian1;
        guardians[1] = guardian2;
        guardians[2] = guardian3;
        uint256 threshold = 2;

        bytes memory installData = abi.encode(guardians, threshold);
        bytes memory installCall = abi.encodeCall(
            wallet.installModule,
            (MODULE_TYPE_VALIDATOR, address(recoveryModule), installData)
        );

        bytes memory execCalldata = _encodeExecuteSingle(address(wallet), 0, installCall);
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), execCalldata);
        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);
    }

    function test_moduleInstalled() public view {
        assertTrue(wallet.isModuleInstalled(MODULE_TYPE_VALIDATOR, address(recoveryModule), ""));
    }

    function test_guardianConfig() public view {
        address[] memory guardians = recoveryModule.getGuardians(address(wallet));
        assertEq(guardians.length, 3);
        assertEq(guardians[0], guardian1);
        assertEq(guardians[1], guardian2);
        assertEq(guardians[2], guardian3);
        assertEq(recoveryModule.getThreshold(address(wallet)), 2);
    }

    function test_initiateRecovery() public {
        address newOwner = makeAddr("newOwner");
        vm.prank(guardian1);
        recoveryModule.initiateRecovery(address(wallet), newOwner);

        (address proposed, uint256 confirmCount,, bool executed) =
            recoveryModule.getRecoveryRequest(address(wallet), 0);
        assertEq(proposed, newOwner);
        assertEq(confirmCount, 1);
        assertFalse(executed);
        assertTrue(recoveryModule.hasConfirmed(address(wallet), 0, guardian1));
    }

    function test_initiateRecovery_notGuardian() public {
        address notGuardian = makeAddr("notGuardian");
        vm.prank(notGuardian);
        vm.expectRevert();
        recoveryModule.initiateRecovery(address(wallet), makeAddr("newOwner"));
    }

    function test_confirmRecovery() public {
        address newOwner = makeAddr("newOwner");
        vm.prank(guardian1);
        recoveryModule.initiateRecovery(address(wallet), newOwner);

        vm.prank(guardian2);
        recoveryModule.confirmRecovery(address(wallet), 0);

        (, uint256 confirmCount,,) = recoveryModule.getRecoveryRequest(address(wallet), 0);
        assertEq(confirmCount, 2);
    }

    function test_confirmRecovery_cannotDoubleConfirm() public {
        address newOwner = makeAddr("newOwner");
        vm.prank(guardian1);
        recoveryModule.initiateRecovery(address(wallet), newOwner);

        vm.prank(guardian1);
        vm.expectRevert();
        recoveryModule.confirmRecovery(address(wallet), 0);
    }

    function test_getRecoveryCalldata_thresholdMet() public {
        address newOwner = makeAddr("newOwner");
        vm.prank(guardian1);
        recoveryModule.initiateRecovery(address(wallet), newOwner);

        vm.prank(guardian2);
        recoveryModule.confirmRecovery(address(wallet), 0);

        bytes memory callData = recoveryModule.getRecoveryCalldata(address(wallet), 0);
        assertTrue(callData.length > 0);
    }

    function test_getRecoveryCalldata_belowThreshold() public {
        address newOwner = makeAddr("newOwner");
        vm.prank(guardian1);
        recoveryModule.initiateRecovery(address(wallet), newOwner);

        vm.expectRevert();
        recoveryModule.getRecoveryCalldata(address(wallet), 0);
    }

    function test_recoveryNonceIncrement() public {
        vm.prank(guardian1);
        recoveryModule.initiateRecovery(address(wallet), makeAddr("newOwner1"));
        assertEq(recoveryModule.getRecoveryNonce(address(wallet)), 1);

        vm.prank(guardian1);
        recoveryModule.initiateRecovery(address(wallet), makeAddr("newOwner2"));
        assertEq(recoveryModule.getRecoveryNonce(address(wallet)), 2);
    }

    function test_uninstallModule() public {
        bytes memory uninstallCall = abi.encodeCall(
            wallet.uninstallModule,
            (MODULE_TYPE_VALIDATOR, address(recoveryModule), "")
        );

        bytes memory execCalldata = _encodeExecuteSingle(address(wallet), 0, uninstallCall);
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), execCalldata);
        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        assertFalse(wallet.isModuleInstalled(MODULE_TYPE_VALIDATOR, address(recoveryModule), ""));
    }
}
