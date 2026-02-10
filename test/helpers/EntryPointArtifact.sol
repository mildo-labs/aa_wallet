// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.28;

import {EntryPoint} from "account-abstraction/core/EntryPoint.sol";
import {SenderCreator} from "account-abstraction/core/SenderCreator.sol";

/// @dev Helper that deploys the real eth-infinitism EntryPoint for testing.
///      Separated into its own file to isolate account-abstraction type imports.
contract EntryPointDeployer {
    address public deployed;
    address public senderCreator;

    constructor() {
        EntryPoint ep = new EntryPoint();
        deployed = address(ep);
        senderCreator = address(ep.senderCreator());
    }

    /// @dev Creates a standalone SenderCreator whose msg.sender will be the caller.
    ///      Use vm.prank(entryPoint) before calling this to set the right entryPoint.
    function deploySenderCreator() external returns (address) {
        return address(new SenderCreator());
    }
}
