// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {MERAWalletLoginRegistryTypes} from "../types/MERAWalletLoginRegistryTypes.sol";

/// @notice Events emitted by MERAWalletLoginRegistry.
interface IMERAWalletLoginRegistryEvents {
    /// @notice Emitted when a factory is authorized.
    event FactoryAdded(address indexed factory);
    /// @notice Emitted when the authorization verifier changes.
    event AuthorizationVerifierUpdated(address indexed previousVerifier, address indexed newVerifier);
    /// @notice Emitted when a registration commitment is stored.
    event LoginCommitmentMade(bytes32 indexed commitment, uint256 committedAt);
    /// @notice Emitted when a login is registered for a wallet.
    event LoginRegistered(bytes32 indexed loginHash, string login, address indexed wallet, address indexed factory);
    /// @notice Emitted when a login is bound to the canonical parent epoch in which it was registered.
    event LoginRegistrationEpochRecorded(bytes32 indexed loginHash, uint256 indexed parentEpoch);
    /// @notice Emitted once when an immutable wallet identity is registered.
    event WalletIdentityRegistered(bytes32 indexed walletId, address indexed wallet);
    /// @notice Emitted when a referrer is recorded for a login.
    event LoginReferralRecorded(bytes32 indexed loginHash, bytes32 indexed referrerLoginHash, string referrerLogin);
    /// @notice Emitted when login ownership moves between wallets.
    event LoginTransferred(
        bytes32 indexed loginHash, string login, address indexed previousWallet, address indexed newWallet
    );
    /// @notice Emitted when login migration is requested.
    event LoginMigrationRequested(
        bytes32 indexed oldLoginHash,
        string oldLogin,
        bytes32 indexed newLoginHash,
        string newLogin,
        address indexed previousWallet,
        address newWallet
    );
    /// @notice Emitted when login migration is cancelled.
    event LoginMigrationCancelled(
        bytes32 indexed oldLoginHash,
        string oldLogin,
        bytes32 indexed newLoginHash,
        address indexed previousWallet,
        address newWallet
    );
    /// @notice Emitted when login migration is confirmed.
    event LoginMigrationConfirmed(
        bytes32 indexed oldLoginHash,
        string oldLogin,
        bytes32 indexed newLoginHash,
        string newLogin,
        address indexed previousWallet,
        address newWallet
    );
    /// @notice Emitted when a satellite registry applies an authorizer-approved canonical login swap.
    event CanonicalLoginMigrationApplied(
        bytes32 indexed oldLoginHash,
        bytes32 indexed newLoginHash,
        address indexed previousWallet,
        address newWallet,
        uint256 nonce
    );
    /// @notice Emitted when the base paid-login price changes.
    event BaseLoginPriceUpdated(uint256 previousPrice, uint256 newPrice);
    /// @notice Emitted when the short-login multiplier changes.
    event LoginPriceMultiplierUpdated(uint256 previousMultiplier, uint256 newMultiplier);
    /// @notice Emitted when collected ETH is withdrawn.
    event EthWithdrawn(address indexed to, uint256 amount);
    /// @notice Emitted when the resolver assigned to future WalletMera nodes changes.
    event DefaultResolverUpdated(address indexed previousResolver, address indexed newResolver);
    /// @notice Emitted when the restricted direct-service-node operator changes.
    event ServiceOperatorUpdated(address indexed previousOperator, address indexed newOperator);
    /// @notice Emitted when governance changes the service operator's one-shot label allowlist.
    event ServiceLabelAllowed(bytes32 indexed label, bool allowed);
    /// @notice Emitted when governance or the service operator creates a direct service node.
    event ServiceDomainRegistered(
        bytes32 indexed node, bytes32 indexed label, address indexed nodeOwner, address target
    );
    /// @notice Emitted when governance schedules a parent activation or legacy status update.
    event ParentNodeChangeProposed(
        MERAWalletLoginRegistryTypes.ParentNodeChangeKind indexed kind,
        bytes32 indexed node,
        bool enabled,
        uint64 executeAfter
    );
    /// @notice Emitted when governance cancels the pending parent operation.
    event ParentNodeChangeCancelled(
        MERAWalletLoginRegistryTypes.ParentNodeChangeKind indexed kind, bytes32 indexed node, bool enabled
    );
    /// @notice Emitted after a new current parent replaces the previous parent.
    event ParentNodeActivated(
        bytes32 indexed previousParentNode,
        bytes32 indexed newParentNode,
        uint256 previousParentEpoch,
        uint256 newParentEpoch,
        uint256 nonce
    );
    /// @notice Emitted when a retired parent is enabled for legacy resolution or disabled.
    event LegacyParentNodeStatusUpdated(
        bytes32 indexed parentNode, bool enabled, uint256 indexed parentEpoch, uint256 nonce
    );
    /// @notice Emitted when a virtual login alias is materialized as an ENS Registry node.
    event LoginNodeSynced(bytes32 indexed parentNode, bytes32 indexed loginHash, bytes32 indexed node, address wallet);
}
