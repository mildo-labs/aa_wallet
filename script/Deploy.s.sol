// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {AAWallet} from "../src/AAWallet.sol";
import {AAWalletFactory} from "../src/AAWalletFactory.sol";

/// @title Deploy
/// @notice Deploys the AAWalletFactory (which creates the singleton AAWallet implementation).
/// @dev Usage:
///   forge script script/Deploy.s.sol:Deploy \
///     --rpc-url $RPC_URL --private-key $PRIVATE_KEY --broadcast --verify
///
///   Required env vars:
///     ENTRYPOINT — Address of the deployed EntryPoint v0.8 (default: canonical 0x4337...)
contract Deploy is Script {
    address constant CANONICAL_ENTRYPOINT = 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108;

    function run() external {
        address entryPoint = vm.envOr("ENTRYPOINT", CANONICAL_ENTRYPOINT);

        vm.startBroadcast();

        AAWalletFactory factory = new AAWalletFactory(IEntryPoint(entryPoint));
        address implementation = address(factory.walletImplementation());

        vm.stopBroadcast();

        console.log("AAWalletFactory deployed at:", address(factory));
        console.log("AAWallet implementation at: ", implementation);
        console.log("EntryPoint:                 ", entryPoint);
    }
}
