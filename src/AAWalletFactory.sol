// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {IEntryPoint} from "@openzeppelin/contracts/interfaces/draft-IERC4337.sol";
import {AAWallet} from "./AAWallet.sol";

/// @title AAWalletFactory
/// @notice Factory for deterministic deployment of AAWallet proxies via CREATE2.
/// @dev The owner address is mixed into the CREATE2 salt to prevent frontrunning attacks.
///      Calling createAccount with the same (owner, salt) is idempotent — it returns the existing address.
contract AAWalletFactory {
    AAWallet public immutable walletImplementation;

    event AccountCreated(address indexed account, address indexed owner, uint256 salt);

    constructor(IEntryPoint /* _entryPoint */) {
        walletImplementation = new AAWallet();
    }

    /// @notice Deploys a new AAWallet proxy or returns the existing one.
    /// @param owner  The ECDSA signer that owns the wallet.
    /// @param salt   User-chosen salt for address derivation.
    /// @return account The address of the (new or existing) wallet proxy.
    function createAccount(address owner, uint256 salt) external returns (address account) {
        account = getAddress(owner, salt);
        if (account.code.length > 0) return account;

        account = address(
            new ERC1967Proxy{salt: _salt(owner, salt)}(
                address(walletImplementation),
                abi.encodeCall(AAWallet.initialize, (owner))
            )
        );
        emit AccountCreated(account, owner, salt);
    }

    /// @notice Computes the counterfactual address of a wallet before deployment.
    /// @param owner  The ECDSA signer.
    /// @param salt   User-chosen salt.
    /// @return The predicted wallet proxy address.
    function getAddress(address owner, uint256 salt) public view returns (address) {
        return Create2.computeAddress(
            _salt(owner, salt),
            keccak256(
                abi.encodePacked(
                    type(ERC1967Proxy).creationCode,
                    abi.encode(address(walletImplementation), abi.encodeCall(AAWallet.initialize, (owner)))
                )
            )
        );
    }

    /// @dev Derives the CREATE2 salt by binding the owner into it.
    function _salt(address owner, uint256 salt) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(owner, salt));
    }
}
