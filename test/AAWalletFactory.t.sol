// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PackedUserOperation, IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {AAWallet} from "../src/AAWallet.sol";
import {AAWalletFactory} from "../src/AAWalletFactory.sol";
import {UserOpHelper} from "./helpers/UserOpHelper.sol";

contract AAWalletFactoryTest is UserOpHelper {
    address public ep;
    AAWalletFactory public factory;

    address public owner;
    uint256 public ownerKey;
    address payable public beneficiary;

    function setUp() public {
        ep = _deployEntryPoint();
        factory = new AAWalletFactory(IEntryPoint(ep));
        (owner, ownerKey) = makeAddrAndKey("owner");
        beneficiary = payable(makeAddr("beneficiary"));
    }

    function test_createAccount_deterministic() public {
        address predicted = factory.getAddress(owner, 0);
        address actual = factory.createAccount(owner, 0);
        assertEq(predicted, actual);
        assertTrue(actual.code.length > 0);
    }

    function test_createAccount_idempotent() public {
        address first = factory.createAccount(owner, 0);
        address second = factory.createAccount(owner, 0);
        assertEq(first, second);
    }

    function test_createAccount_differentOwners() public {
        address owner2 = makeAddr("owner2");
        address acc1 = factory.createAccount(owner, 0);
        address acc2 = factory.createAccount(owner2, 0);
        assertTrue(acc1 != acc2);
    }

    function test_createAccount_differentSalts() public {
        address acc1 = factory.createAccount(owner, 0);
        address acc2 = factory.createAccount(owner, 1);
        assertTrue(acc1 != acc2);
    }

    function test_createAccount_ownerIsSet() public {
        address acc = factory.createAccount(owner, 0);
        AAWallet wallet = AAWallet(payable(acc));
        assertEq(wallet.signer(), owner);
    }

    function test_createAccount_viaEntryPoint() public {
        address predicted = factory.getAddress(owner, 42);
        vm.deal(predicted, 10 ether);

        bytes memory initCode = abi.encodePacked(
            address(factory),
            abi.encodeCall(factory.createAccount, (owner, 42))
        );

        bytes memory execCalldata = _encodeExecuteSingle(address(0), 0, "");
        PackedUserOperation memory userOp = buildUserOpWithInitCode(predicted, 0, execCalldata, initCode);
        userOp = signUserOp(userOp, ownerKey, ep);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        _handleOps(ops, beneficiary, ep);

        assertTrue(predicted.code.length > 0);
        assertEq(AAWallet(payable(predicted)).signer(), owner);
    }

    function test_getAddress_beforeDeploy() public view {
        address predicted = factory.getAddress(owner, 99);
        assertEq(predicted.code.length, 0);
        assertTrue(predicted != address(0));
    }
}
