// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PackedUserOperation, IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {MODULE_TYPE_VALIDATOR} from "@openzeppelin/contracts/interfaces/draft-IERC7579.sol";
import {AAWallet} from "../../src/AAWallet.sol";
import {AAWalletFactory} from "../../src/AAWalletFactory.sol";
import {SpendLimitModule} from "../../src/modules/SpendLimitModule.sol";
import {UserOpHelper} from "../helpers/UserOpHelper.sol";

contract SpendLimitModuleTest is UserOpHelper {
    address public ep;
    AAWalletFactory public factory;
    AAWallet public wallet;
    SpendLimitModule public spendModule;

    address public owner;
    uint256 public ownerKey;
    address public sessionSigner;
    uint256 public sessionSignerKey;
    address payable public beneficiary;

    function setUp() public {
        ep = _deployEntryPoint();
        factory = new AAWalletFactory(IEntryPoint(ep));
        (owner, ownerKey) = makeAddrAndKey("owner");
        (sessionSigner, sessionSignerKey) = makeAddrAndKey("sessionSigner");
        beneficiary = payable(makeAddr("beneficiary"));

        wallet = AAWallet(payable(factory.createAccount(owner, 0)));
        vm.deal(address(wallet), 10 ether);

        spendModule = new SpendLimitModule();
        _installSpendModule();
    }

    function _installSpendModule() internal {
        address[] memory tokens = new address[](1);
        tokens[0] = address(0);
        uint256[] memory limits = new uint256[](1);
        limits[0] = 1 ether;
        uint48[] memory periods = new uint48[](1);
        periods[0] = 1 days;

        bytes memory installData = abi.encode(sessionSigner, tokens, limits, periods);
        bytes memory installCall = abi.encodeCall(
            wallet.installModule,
            (MODULE_TYPE_VALIDATOR, address(spendModule), installData)
        );

        bytes memory execCalldata = _encodeExecuteSingle(address(wallet), 0, installCall);
        PackedUserOperation memory userOp = buildUserOp(address(wallet), wallet.getNonce(), execCalldata);
        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);
    }

    function test_moduleInstalled() public view {
        assertTrue(wallet.isModuleInstalled(MODULE_TYPE_VALIDATOR, address(spendModule), ""));
    }

    function test_spendLimitConfig() public view {
        (uint256 limit, uint256 spent, uint48 resetTime, uint48 period) =
            spendModule.getSpendLimit(address(wallet), address(0));
        assertEq(limit, 1 ether);
        assertEq(spent, 0);
        assertEq(period, 1 days);
        assertTrue(resetTime > 0);
    }

    function test_signerConfig() public view {
        assertEq(spendModule.getSigner(address(wallet)), sessionSigner);
    }

    function test_validateUserOp_viaModule() public {
        uint256 moduleNonce = uint256(uint160(address(spendModule))) << 96;

        bytes memory execCalldata = _encodeExecuteSingle(makeAddr("recipient"), 0.5 ether, "");
        PackedUserOperation memory userOp = buildUserOp(address(wallet), moduleNonce, execCalldata);
        userOp = signUserOp(userOp, sessionSignerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        assertEq(makeAddr("recipient").balance, 0.5 ether);
    }

    function test_spendLimitTracking() public {
        uint256 moduleNonce = uint256(uint160(address(spendModule))) << 96;

        bytes memory execCalldata = _encodeExecuteSingle(makeAddr("recipient"), 0.3 ether, "");
        PackedUserOperation memory userOp = buildUserOp(address(wallet), moduleNonce, execCalldata);
        userOp = signUserOp(userOp, sessionSignerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        (, uint256 spent,,) = spendModule.getSpendLimit(address(wallet), address(0));
        assertEq(spent, 0.3 ether);
    }

    function test_spendLimitReset() public {
        uint256 moduleNonce = uint256(uint160(address(spendModule))) << 96;

        bytes memory execCalldata = _encodeExecuteSingle(makeAddr("recipient"), 0.5 ether, "");
        PackedUserOperation memory userOp = buildUserOp(address(wallet), moduleNonce, execCalldata);
        userOp = signUserOp(userOp, sessionSignerKey, ep);
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        (, uint256 spentBefore,,) = spendModule.getSpendLimit(address(wallet), address(0));
        assertEq(spentBefore, 0.5 ether);

        vm.warp(block.timestamp + 1 days + 1);

        moduleNonce = uint256(uint160(address(spendModule))) << 96 | 1;
        execCalldata = _encodeExecuteSingle(makeAddr("recipient2"), 0.2 ether, "");
        userOp = buildUserOp(address(wallet), moduleNonce, execCalldata);
        userOp = signUserOp(userOp, sessionSignerKey, ep);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        (, uint256 spentAfter,,) = spendModule.getSpendLimit(address(wallet), address(0));
        assertEq(spentAfter, 0.2 ether);
    }
}
