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
    /// @notice Required delay before a canonical ENS parent operation can execute.
    function PARENT_NODE_CHANGE_DELAY() external view returns (uint256);
    /// @notice ENS namehash of the current active parent namespace.
    function parentNode() external view returns (bytes32);
    /// @notice Current parent namespace epoch; starts at one and increments on every activation.
    function parentEpoch() external view returns (uint256);
    /// @notice Shared ordered nonce for canonical and satellite parent changes.
    function parentNodeChangeNonce() external view returns (uint256);
    /// @notice Lifecycle status of a known parent namespace.
    function parentNodeStatus(bytes32 node) external view returns (MERAWalletLoginRegistryTypes.ParentNodeStatus);
    /// @notice Activation epoch of a known parent namespace.
    function parentNodeActivationEpoch(bytes32 node) external view returns (uint256);
    /// @notice Final active epoch of a retired parent; zero while active or unsupported.
    function parentNodeRetirementEpoch(bytes32 node) external view returns (uint256);
    /// @notice Canonical parent epoch assigned to a registered login.
    function loginRegistrationEpoch(bytes32 loginHash) external view returns (uint256);
    /// @notice Returns whether this registry has ever allocated `node` as an ENS record.
    function nodeEverAllocated(bytes32 node) external view returns (bool);
    /// @notice Returns whether this registry has ever allocated a direct child below `node`.
    function nodeHasSubnodeHistory(bytes32 node) external view returns (bool);
    /// @notice Pending canonical parent operation.
    function pendingParentNodeChange()
        external
        view
        returns (
            MERAWalletLoginRegistryTypes.ParentNodeChangeKind kind,
            bytes32 node,
            bool enabled,
            uint64 executeAfter
        );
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
    /// @notice Schedules activation of a fresh ENS parent after the fixed delay.
    function proposeParentNode(bytes32 newParentNode) external;
    /// @notice Schedules enabling or disabling an already retired ENS parent.
    function proposeLegacyParentNodeStatus(bytes32 legacyParentNode, bool enabled) external;
    /// @notice Cancels the single pending canonical parent operation.
    function cancelParentNodeChange() external;
    /// @notice Executes the pending canonical parent operation after its fixed delay.
    function executeParentNodeChange() external;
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

    /// @notice Creates an unused direct service node below {parentNode}.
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

    /// @notice Applies an authorizer-approved canonical parent activation on a satellite registry.
    function applyAuthorizedParentNodeMigration(
        bytes32 previousParentNode,
        bytes32 newParentNode,
        uint256 newParentEpoch,
        uint256 deadline,
        bytes calldata authorization
    ) external;

    /// @notice Applies an authorizer-approved canonical legacy-parent status update on a satellite registry.
    function applyAuthorizedLegacyParentNodeStatus(
        bytes32 legacyParentNode,
        bool enabled,
        uint256 expectedParentEpoch,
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
    /// @notice Returns the ENS node for `login` below a known parent, including disabled history.
    function nodeOfAtParent(bytes32 targetParentNode, string calldata login) external view returns (bytes32);
    /// @notice Returns whether the parent currently accepts ENS resolution.
    function isSupportedParentNode(bytes32 targetParentNode) external view returns (bool);
    /// @notice Returns whether a login is valid below an active or legacy parent.
    function isLoginEligibleAtParent(bytes32 targetParentNode, bytes32 loginHash) external view returns (bool);
    /// @notice Materializes a virtual active/legacy login node without changing its children.
    function syncLoginNode(bytes32 targetParentNode, string calldata login) external returns (bytes32 node);
    /// @notice Materializes several virtual login nodes below one active/legacy parent.
    function syncLoginNodes(bytes32 targetParentNode, string[] calldata logins)
        external
        returns (bytes32[] memory nodes);
    /// @notice Returns the login hash represented by a materialized ENS node.
    function loginHashByNode(bytes32 node) external view returns (bytes32 loginHash);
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
