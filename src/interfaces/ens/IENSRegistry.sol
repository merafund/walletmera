// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

/// @notice ENS Registry-compatible ownership, resolver and TTL interface.
interface IENSRegistry {
    event NewOwner(bytes32 indexed node, bytes32 indexed label, address owner);
    event Transfer(bytes32 indexed node, address owner);
    event NewResolver(bytes32 indexed node, address resolver);
    event NewTTL(bytes32 indexed node, uint64 ttl);
    event ApprovalForAll(address indexed owner, address indexed operator, bool approved);

    function setRecord(bytes32 node, address newOwner, address newResolver, uint64 newTTL) external;
    function setSubnodeRecord(bytes32 node, bytes32 label, address newOwner, address newResolver, uint64 newTTL)
        external;
    function setSubnodeOwner(bytes32 node, bytes32 label, address newOwner) external returns (bytes32 subnode);
    function setResolver(bytes32 node, address newResolver) external;
    function setOwner(bytes32 node, address newOwner) external;
    function setTTL(bytes32 node, uint64 newTTL) external;
    function setApprovalForAll(address operator, bool approved) external;

    function owner(bytes32 node) external view returns (address);
    function resolver(bytes32 node) external view returns (address);
    function ttl(bytes32 node) external view returns (uint64);
    function recordExists(bytes32 node) external view returns (bool);
    function isApprovedForAll(address nodeOwner, address operator) external view returns (bool);
}
