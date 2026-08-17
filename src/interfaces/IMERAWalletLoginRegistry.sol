// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {IMERAWalletLoginRegistryMigration} from "./IMERAWalletLoginRegistryMigration.sol";
import {MERAWalletLoginRegistryTypes} from "../types/MERAWalletLoginRegistryTypes.sol";
import {IENSRegistry} from "./ens/IENSRegistry.sol";

/// @notice External API of MERAWalletLoginRegistry (numeric bounds live in {MERAWalletLoginRegistryConstants}).
interface IMERAWalletLoginRegistry is IMERAWalletLoginRegistryMigration, IENSRegistry {
    /// @notice Authorization verifier used by satellite registrations and migration replays.
    function authorizationVerifier() external view returns (address);
    /// @notice Operating mode selected permanently at registry deployment.
    function REGISTRY_MODE() external view returns (MERAWalletLoginRegistryTypes.RegistryMode);
    /// @notice ENS namehash of the externally owned parent namespace.
    function PARENT_NODE() external view returns (bytes32);
    /// @notice Resolver assigned automatically to newly registered login and service nodes.
    function defaultResolver() external view returns (address);
    /// @notice Restricted operator allowed to create direct service nodes under the parent.
    function serviceOperator() external view returns (address);
    /// @notice Returns whether the service operator may consume a direct label once.
    function isServiceLabelAllowed(bytes32 label) external view returns (bool);
    /// @notice Returns whether `factory` may register logins.
    function isFactory(address factory) external view returns (bool allowed);
    /// @dev Zero means absent; otherwise value is `committedAt + 1` for the matching commitment.
    function commitments(bytes32 commitment) external view returns (uint256 committedAtPlusOne);
    /// @notice Wallet registered for `loginHash`.
    function walletByLoginHash(bytes32 loginHash) external view returns (address wallet);
    /// @notice Login hash registered for `wallet`.
    function loginHashByWallet(address wallet) external view returns (bytes32 loginHash);
    /// @notice Wallet registered for an immutable wallet identity.
    function walletByWalletId(bytes32 walletId) external view returns (address wallet);
    /// @notice Immutable identity assigned to a wallet.
    function walletIdByWallet(address wallet) external view returns (bytes32 walletId);
    /// @notice Referrer login hash recorded for a login hash.
    function referrerLoginHashByLoginHash(bytes32 loginHash) external view returns (bytes32 referrerLoginHash);
    /// @dev Matches the compiler-generated getter for the public mapping (struct fields as a tuple).
    function pendingLoginMigrationByOldLoginHash(bytes32 oldLoginHash)
        external
        view
        returns (address previousWallet, address newWallet, bytes32 newLoginHash);
    /// @notice Expiry timestamp for a pending login migration; zero means absent.
    function pendingLoginMigrationExpiresAtByOldLoginHash(bytes32 oldLoginHash)
        external
        view
        returns (uint256 expiresAt);
    /// @notice Next registry-wide replay nonce for a canonical migration.
    function satelliteMigrationNonce() external view returns (uint256 nonce);
    /// @notice Base paid-login price.
    function baseLoginPrice() external view returns (uint256);
    /// @notice Multiplier applied to shorter paid logins.
    function loginPriceMultiplier() external view returns (uint256);

    /// @notice Allows a wallet factory to register logins.
    function addFactory(address factory) external;
    /// @notice Sets the optional registration authorization verifier.
    function setAuthorizationVerifier(address newVerifier) external;
    /// @notice Updates the resolver assigned to future login and service nodes.
    function setDefaultResolver(address newResolver) external;
    /// @notice Replaces or revokes the restricted service-domain operator.
    function setServiceOperator(address newOperator) external;
    /// @notice Authorizes or revokes one direct label for the restricted service operator.
    function setServiceLabelAllowed(bytes32 label, bool allowed) external;
    /// @notice Sets the base paid-login price.
    function setBaseLoginPrice(uint256 newBaseLoginPrice) external;
    /// @notice Sets the short-login price multiplier.
    function setLoginPriceMultiplier(uint256 newMultiplier) external;
    /// @notice Withdraws collected ETH to the owner.
    function withdraw() external;
    /// @notice Stores a login registration commitment.
    function commit(bytes32 commitment) external;

    /// @notice Registers a wallet after canonical commitment/payment or satellite authorization validation.
    function registerLogin(MERAWalletLoginRegistryTypes.RegistrationParams calldata registration) external payable;

    /// @notice Sets the caller wallet's referrer login once.
    function setReferrer(string calldata referrerLogin) external;

    /// @notice Creates an unused direct service node below {PARENT_NODE}.
    function registerServiceDomain(bytes32 label, address nodeOwner, address target, uint64 nodeTTL)
        external
        returns (bytes32 node);

    /// @notice Applies an authorizer-approved canonical login swap to a satellite registry.
    function applyAuthorizedLoginMigration(
        string calldata oldLogin,
        string calldata newLogin,
        uint256 deadline,
        bytes calldata authorization
    ) external;

    /// @notice Returns the registration price for `login`.
    function priceOf(string calldata login) external view returns (uint256);
    /// @notice Returns the wallet registered to `login`.
    function walletOf(string calldata login) external view returns (address);
    /// @notice Returns the login string registered to `wallet`.
    function loginOf(address wallet) external view returns (string memory);
    /// @notice Returns the login string registered to `loginHash`.
    function loginByHash(bytes32 loginHash) external view returns (string memory);
    /// @notice Returns the immutable wallet identity currently associated with `login`.
    function walletIdOf(string calldata login) external view returns (bytes32 walletId);
    /// @notice Returns the referrer login hash for `login`.
    function referrerLoginHashOf(string calldata login) external view returns (bytes32);
    /// @notice Returns the referrer login string for `login`.
    function referrerLoginOf(string calldata login) external view returns (string memory);
    /// @notice Validates login format and returns its hash.
    function validateLogin(string calldata login) external pure returns (bytes32);
    /// @notice Returns the ENS node assigned to a normalized login.
    function nodeOf(string calldata login) external view returns (bytes32);
    /// @notice Returns whether `node` is protected as a registered login node.
    function isLoginNode(bytes32 node) external view returns (bool);

    /// @notice Computes the commitment required for a future registration.
    function makeCommitment(
        string calldata login,
        bytes32 walletId,
        address wallet,
        address factory,
        bytes32 initParamsHash,
        bytes32 secret,
        uint256 deadline,
        bytes32 authorizationHash,
        string calldata referrerLogin
    ) external pure returns (bytes32);
}
