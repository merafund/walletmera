// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

/// @notice Custom errors for MERAWalletLoginRegistry.
interface IMERAWalletLoginRegistryErrors {
    /// @notice Login string is empty.
    error EmptyLogin();
    /// @notice Address argument is invalid.
    error InvalidAddress();
    /// @notice ETH payment does not match the required price.
    error InvalidPayment();
    /// @notice Login length is outside allowed bounds.
    error InvalidLoginLength();
    /// @notice Login contains an unsupported character.
    error InvalidLoginCharacter();
    /// @notice Login hyphen placement is invalid.
    error InvalidHyphen();
    /// @notice Caller is not an authorized factory.
    error UnauthorizedFactory();
    /// @notice Login is already registered.
    error LoginAlreadyRegistered();
    /// @notice Caller or wallet does not own the requested login.
    error LoginNotOwned();
    /// @notice Wallet already has a registered login.
    error AddressAlreadyHasLogin();
    /// @notice Wallet identity is zero, already registered, or inconsistent with canonical creation.
    error InvalidWalletId();
    /// @notice Referrer login is not registered.
    error ReferrerLoginNotRegistered();
    /// @notice Referrer was already set.
    error ReferrerAlreadySet();
    /// @notice Login cannot refer itself.
    error SelfReferral();
    /// @notice Commitment already exists.
    error CommitmentAlreadyExists();
    /// @notice Commitment was not found.
    error CommitmentNotFound();
    /// @notice Commitment is younger than the minimum age.
    error CommitmentTooNew();
    /// @notice Commitment is older than the maximum age.
    error CommitmentExpired();
    /// @notice Migration target wallet must differ from the caller.
    error SameWallet();
    /// @notice Login migration is already pending.
    error LoginMigrationAlreadyPending();
    /// @notice Login migration was not found.
    error LoginMigrationNotFound();
    /// @notice Caller is not the wallet that requested migration.
    error LoginMigrationNotRequester();
    /// @notice Caller is not the wallet expected to confirm migration.
    error LoginMigrationNotConfirmingWallet();
    /// @notice Login migration state no longer matches registry ownership.
    error LoginMigrationStale();
    /// @notice Migrating wallets do not share guardian and emergency roles.
    error LoginMigrationGuardianEmergencyMismatch();
    /// @notice Base login price is outside allowed bounds.
    error InvalidBaseLoginPrice();
    /// @notice Login price multiplier is outside allowed bounds.
    error InvalidLoginPriceMultiplier();
    /// @notice No ETH is available to withdraw.
    error NothingToWithdraw();
    /// @notice ETH withdrawal failed.
    error WithdrawFailed();
    /// @notice Registration requires an authorization verifier, but none is set.
    error AuthorizationVerifierNotSet();
    /// @notice Function is available only on the canonical registry.
    error CanonicalRegistryOnly();
    /// @notice Function is available only on satellite registries.
    error SatelliteRegistryOnly();
    /// @notice Referral data is canonical metadata and cannot be written on a satellite registry.
    error SatelliteReferralNotAllowed();
    /// @notice ENS parent namehash cannot be zero.
    error InvalidParentNode();
    /// @notice Caller is neither the node owner nor an approved ENS operator.
    error UnauthorizedNodeOperation();
    /// @notice Registered login nodes can only move through the login migration flow.
    error ProtectedLoginNode();
    /// @notice The requested ENS node already has an owner.
    error NodeAlreadyExists();
    /// @notice A released ENS node still has historical descendants and cannot be reassigned.
    error NodeHasSubnodeHistory();
    /// @notice Parent resolver records are controlled by the registry default resolver.
    error ProtectedParentNode();
    /// @notice Caller is not the registry owner or the restricted service operator.
    error UnauthorizedServiceOperator();
    /// @notice The service operator was not authorized to consume this direct label.
    error ServiceLabelNotAllowed();
    /// @notice A service target requires the configured WalletMera resolver.
    error DefaultResolverNotSet();
    /// @notice Another timelocked parent operation is already pending.
    error ParentNodeChangeAlreadyPending();
    /// @notice No timelocked parent operation is pending.
    error ParentNodeChangeNotPending();
    /// @notice The pending parent operation has not reached its execution time.
    error ParentNodeChangeNotReady();
    /// @notice The requested parent lifecycle transition is invalid.
    error InvalidParentNodeStatus();
    /// @notice The parent is not enabled for active or legacy resolution.
    error ParentNodeNotSupported();
    /// @notice The login did not exist while the requested legacy parent was active.
    error ParentNodeLoginNotEligible();
    /// @notice A parent previously used by this registry cannot become active again.
    error ParentNodeAlreadyUsed();
    /// @notice Direct subnode writes are allowed only below the active parent.
    error ParentNodeDirectWritesDisabled();
    /// @notice The parent epoch supplied by a registration or migration is invalid.
    error InvalidParentEpoch();
    /// @notice The signed parent update no longer matches the satellite state.
    error ParentNodeAuthorizationStale();
}
