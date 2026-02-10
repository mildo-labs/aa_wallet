// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {AAPaymaster} from "../src/AAPaymaster.sol";

/// @title DeployPaymaster
/// @notice Deploys the AAPaymaster verifying paymaster.
/// @dev Usage:
///   forge script script/DeployPaymaster.s.sol:DeployPaymaster \
///     --rpc-url $RPC_URL --private-key $PRIVATE_KEY --broadcast --verify
///
///   Required env vars:
///     VERIFYING_SIGNER — Address of the off-chain signer that authorizes gas sponsorship
///     PAYMASTER_OWNER  — Admin address that can rotate signers, withdraw funds
///     ENTRYPOINT       — (optional) EntryPoint address, defaults to canonical v0.8
///     DEPOSIT_AMOUNT   — (optional) Initial deposit in wei, defaults to 0
///     STAKE_AMOUNT     — (optional) Initial stake in wei, defaults to 0
///     UNSTAKE_DELAY    — (optional) Unstake delay in seconds, defaults to 86400 (1 day)
contract DeployPaymaster is Script {
    address constant CANONICAL_ENTRYPOINT = 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108;

    function run() external {
        address entryPoint = vm.envOr("ENTRYPOINT", CANONICAL_ENTRYPOINT);
        address verifyingSigner = vm.envAddress("VERIFYING_SIGNER");
        address paymasterOwner = vm.envAddress("PAYMASTER_OWNER");
        uint256 depositAmount = vm.envOr("DEPOSIT_AMOUNT", uint256(0));
        uint256 stakeAmount = vm.envOr("STAKE_AMOUNT", uint256(0));
        uint32 unstakeDelay = uint32(vm.envOr("UNSTAKE_DELAY", uint256(86400)));

        vm.startBroadcast();

        AAPaymaster paymaster = new AAPaymaster(
            IEntryPoint(entryPoint),
            verifyingSigner,
            paymasterOwner
        );

        if (depositAmount > 0) {
            paymaster.deposit{value: depositAmount}();
        }

        if (stakeAmount > 0) {
            paymaster.addStake{value: stakeAmount}(unstakeDelay);
        }

        vm.stopBroadcast();

        console.log("AAPaymaster deployed at:    ", address(paymaster));
        console.log("EntryPoint:                 ", entryPoint);
        console.log("Verifying signer:           ", verifyingSigner);
        console.log("Owner:                      ", paymasterOwner);
    }
}
