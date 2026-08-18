// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {IMERAENSResolverHooks} from "./IMERAENSResolverHooks.sol";

/// @notice ENS address and ENSIP-10 wildcard resolution interface used by WalletMera.
interface IMERAENSResolver is IMERAENSResolverHooks {
    event AddrChanged(bytes32 indexed node, address addr);
    event AddressChanged(bytes32 indexed node, uint256 coinType, bytes newAddress);
    event AddressRecordsReset(bytes32 indexed node, uint256 generation);

    function addressRecordGeneration(bytes32 node) external view returns (uint256);
    function addr(bytes32 node) external view returns (address payable);
    function addr(bytes32 node, uint256 coinType) external view returns (bytes memory);
    function setAddr(bytes32 node, address newAddress) external;
    function setAddr(bytes32 node, uint256 coinType, bytes calldata newAddress) external;
    function resolve(bytes calldata name, bytes calldata data) external view returns (bytes memory);
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}
