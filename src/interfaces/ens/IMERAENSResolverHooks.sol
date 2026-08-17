// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

/// @notice Registry-only hooks required from a WalletMera default resolver.
interface IMERAENSResolverHooks {
    /// @notice Initializes or clears a service-domain Ethereum address.
    function setAddrFromRegistry(bytes32 node, address newAddress) external;
    /// @notice Emits the current dynamic login-address records after registration or migration.
    function syncLoginAddrFromRegistry(bytes32 node) external;
}
