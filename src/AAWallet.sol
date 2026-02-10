// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {AccountERC7579} from "@openzeppelin/contracts/account/extensions/draft-AccountERC7579.sol";
import {SignerECDSA} from "@openzeppelin/contracts/utils/cryptography/signers/SignerECDSA.sol";
import {ERC721Holder} from "@openzeppelin/contracts/token/ERC721/utils/ERC721Holder.sol";
import {ERC1155Holder} from "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";


/// @title AAWallet
/// @notice ERC-4337 smart account with ERC-7579 modular architecture and UUPS upgradeability.
/// @dev Inherits OpenZeppelin's AccountERC7579 for ERC-4337 + ERC-7579 support, SignerECDSA for
///      native ECDSA signature validation, and UUPSUpgradeable for proxy-based upgrades.
///
///      Validation flow:
///      - If the UserOp nonce key encodes a validator module address, the module validates it.
///      - Otherwise, falls back to native ECDSA validation via SignerECDSA._rawSignatureValidation.
contract AAWallet is Initializable, AccountERC7579, SignerECDSA, UUPSUpgradeable, ERC721Holder, ERC1155Holder {
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() SignerECDSA(address(0)) {
        _disableInitializers();
    }

    /// @notice Initializes the wallet with an ECDSA owner.
    /// @param owner The address that owns this wallet and can sign UserOperations.
    function initialize(address owner) external initializer {
        _setSigner(owner);
    }

    /// @inheritdoc AccountERC7579
    function accountId() public pure override returns (string memory) {
        return "aawallet.aawallet.v1";
    }

    /// @dev Override _rawSignatureValidation to use SignerECDSA instead of AccountERC7579's default (which returns false).
    function _rawSignatureValidation(
        bytes32 hash,
        bytes calldata signature
    ) internal view virtual override(AccountERC7579, SignerECDSA) returns (bool) {
        return SignerECDSA._rawSignatureValidation(hash, signature);
    }

    /// @dev Only the account itself (via UserOp) or the EntryPoint can authorize upgrades.
    function _authorizeUpgrade(address) internal virtual override onlyEntryPointOrSelf {}

    /// @dev ERC-165 support for Account, ERC-7579, ERC-721 receiver, ERC-1155 receiver.
    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC1155Holder) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}
