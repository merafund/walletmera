// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {MERAWalletLoginRegistryTypes} from "../types/MERAWalletLoginRegistryTypes.sol";

/// @notice Verifier hooks used by satellite registries for canonical login registrations and swaps.
interface IMERALoginAuthorizationVerifier {
    /// @notice Validates a login registration request, immutable identity, and initial active state.
    /// @param params Registration context supplied by {MERAWalletLoginRegistry}.
    /// @dev Reverts when the registration is not authorized.
    function validateRegistration(MERAWalletLoginRegistryTypes.RegistrationValidationParams calldata params)
        external
        view
        returns (uint256 parentEpoch);

    /// @notice Validates a canonical login swap before a satellite registry applies it.
    /// @param params Migration context supplied by {MERAWalletLoginRegistry}.
    /// @dev Reverts when the migration replay is not authorized.
    function validateMigration(MERAWalletLoginRegistryTypes.MigrationValidationParams calldata params) external view;

    /// @notice Validates an exact canonical ENS parent migration before satellite replay.
    function validateParentNodeMigration(
        MERAWalletLoginRegistryTypes.ParentNodeMigrationValidationParams calldata params
    ) external view;

    /// @notice Validates an exact canonical legacy-parent status update before satellite replay.
    function validateParentNodeStatus(MERAWalletLoginRegistryTypes.ParentNodeStatusValidationParams calldata params)
        external
        view;
}
