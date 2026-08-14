// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IMERAWalletLoginRegistry} from "./interfaces/IMERAWalletLoginRegistry.sol";
import {IMERAENSResolver} from "./interfaces/ens/IMERAENSResolver.sol";
import {MERAWalletLoginRegistryTypes} from "./types/MERAWalletLoginRegistryTypes.sol";

/// @title MERAWalletENSResolver
/// @notice ENSIP-10 wildcard resolver for WalletMera login, service and user-created subdomains.
contract MERAWalletENSResolver is IMERAENSResolver {
    bytes4 private constant _LEGACY_ADDR_INTERFACE_ID = 0x3b3b57de;
    bytes4 private constant _MULTICOIN_ADDR_INTERFACE_ID = 0xf1cb7e06;
    bytes4 private constant _EXTENDED_RESOLVER_INTERFACE_ID = 0x9061b923;
    uint256 private constant _ETH_COIN_TYPE = 60;

    IMERAWalletLoginRegistry public immutable LOGIN_REGISTRY;

    mapping(bytes32 node => address target) private _addresses;

    error InvalidRegistry();
    error CanonicalRegistryOnly();
    error UnauthorizedAddressUpdate();
    error ProtectedLoginNode();
    error InvalidCoinType();
    error InvalidAddressBytes();
    error InvalidDNSName();
    error NameOutsideParent();
    error InvalidResolveData();
    error UnsupportedResolverProfile();
    error ResolverCallFailed();

    constructor(address loginRegistry) {
        require(loginRegistry.code.length != 0, InvalidRegistry());
        LOGIN_REGISTRY = IMERAWalletLoginRegistry(loginRegistry);
    }

    /// @inheritdoc IMERAENSResolver
    function addr(bytes32 node) external view override returns (address payable) {
        return payable(_addressOf(node));
    }

    /// @inheritdoc IMERAENSResolver
    function addr(bytes32 node, uint256 coinType) external view override returns (bytes memory) {
        if (coinType != _ETH_COIN_TYPE) {
            return "";
        }
        return abi.encodePacked(_addressOf(node));
    }

    /// @inheritdoc IMERAENSResolver
    function setAddr(bytes32 node, address newAddress) external override {
        _requireAddressAuthorised(node);
        _setAddress(node, newAddress);
    }

    /// @inheritdoc IMERAENSResolver
    function setAddr(bytes32 node, uint256 coinType, bytes calldata newAddress) external override {
        require(coinType == _ETH_COIN_TYPE, InvalidCoinType());
        require(newAddress.length == 20, InvalidAddressBytes());
        address decodedAddress;
        assembly ("memory-safe") {
            decodedAddress := shr(96, calldataload(newAddress.offset))
        }
        _requireAddressAuthorised(node);
        _setAddress(node, decodedAddress);
    }

    /// @inheritdoc IMERAENSResolver
    function setAddrFromRegistry(bytes32 node, address newAddress) external override {
        require(msg.sender == address(LOGIN_REGISTRY), UnauthorizedAddressUpdate());
        require(!LOGIN_REGISTRY.isLoginNode(node), ProtectedLoginNode());
        _setAddress(node, newAddress);
    }

    /// @inheritdoc IMERAENSResolver
    function resolve(bytes calldata name, bytes calldata data) external view override returns (bytes memory) {
        bytes32 node = _validatedNamehash(name);
        bytes4 selector = _validatedResolveData(data, node);
        address configuredResolver = LOGIN_REGISTRY.resolver(node);
        if (configuredResolver != address(0) && configuredResolver != address(this)) {
            return _resolveVia(configuredResolver, name, data);
        }

        if (selector == _LEGACY_ADDR_INTERFACE_ID) {
            return abi.encode(_addressOf(node));
        }
        uint256 coinType;
        assembly ("memory-safe") {
            coinType := calldataload(add(data.offset, 36))
        }
        bytes memory resolvedAddress = coinType == _ETH_COIN_TYPE ? abi.encodePacked(_addressOf(node)) : bytes("");
        return abi.encode(resolvedAddress);
    }

    /// @inheritdoc IMERAENSResolver
    function supportsInterface(bytes4 interfaceId) external pure override returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == _LEGACY_ADDR_INTERFACE_ID
            || interfaceId == _MULTICOIN_ADDR_INTERFACE_ID || interfaceId == _EXTENDED_RESOLVER_INTERFACE_ID;
    }

    function _addressOf(bytes32 node) private view returns (address) {
        if (LOGIN_REGISTRY.isLoginNode(node)) {
            return LOGIN_REGISTRY.owner(node);
        }
        return _addresses[node];
    }

    function _setAddress(bytes32 node, address newAddress) private {
        _addresses[node] = newAddress;
        emit AddrChanged(node, newAddress);
        emit AddressChanged(node, _ETH_COIN_TYPE, abi.encodePacked(newAddress));
    }

    function _requireAddressAuthorised(bytes32 node) private view {
        require(
            LOGIN_REGISTRY.REGISTRY_MODE() == MERAWalletLoginRegistryTypes.RegistryMode.Canonical,
            CanonicalRegistryOnly()
        );
        require(!LOGIN_REGISTRY.isLoginNode(node), ProtectedLoginNode());
        address nodeOwner = LOGIN_REGISTRY.owner(node);
        require(
            nodeOwner != address(0)
                && (msg.sender == nodeOwner || LOGIN_REGISTRY.isApprovedForAll(nodeOwner, msg.sender)),
            UnauthorizedAddressUpdate()
        );
    }

    function _validatedNamehash(bytes calldata name) private view returns (bytes32 node) {
        uint256 labelsCount;
        uint256 offset;
        uint256 nameLength = name.length;
        while (true) {
            require(offset < nameLength, InvalidDNSName());
            uint256 labelLength = uint8(name[offset]);
            ++offset;
            if (labelLength == 0) {
                require(offset == nameLength, InvalidDNSName());
                break;
            }
            require(offset + labelLength <= nameLength, InvalidDNSName());
            ++labelsCount;
            offset += labelLength;
        }
        require(labelsCount != 0, InvalidDNSName());

        bytes32[] memory labelHashes = new bytes32[](labelsCount);
        offset = 0;
        for (uint256 i = 0; i < labelsCount; ++i) {
            uint256 labelLength = uint8(name[offset]);
            ++offset;
            labelHashes[i] = keccak256(name[offset:offset + labelLength]);
            offset += labelLength;
        }

        bytes32 parentNode = LOGIN_REGISTRY.PARENT_NODE();
        bool belowParent;
        for (uint256 i = labelsCount; i != 0; --i) {
            node = keccak256(abi.encodePacked(node, labelHashes[i - 1]));
            if (node == parentNode) {
                belowParent = true;
            }
        }
        require(belowParent, NameOutsideParent());
    }

    function _validatedResolveData(bytes calldata data, bytes32 node) private pure returns (bytes4 selector) {
        require(data.length >= 36, InvalidResolveData());
        bytes32 requestedNode;
        assembly ("memory-safe") {
            selector := calldataload(data.offset)
            requestedNode := calldataload(add(data.offset, 4))
        }
        require(requestedNode == node, InvalidResolveData());

        if (selector == _LEGACY_ADDR_INTERFACE_ID) {
            require(data.length == 36, InvalidResolveData());
            return selector;
        }
        if (selector == _MULTICOIN_ADDR_INTERFACE_ID) {
            require(data.length == 68, InvalidResolveData());
            return selector;
        }
        revert UnsupportedResolverProfile();
    }

    function _resolveVia(address configuredResolver, bytes calldata name, bytes calldata data)
        private
        view
        returns (bytes memory result)
    {
        (bool supportsCallOk, bytes memory supportsData) = configuredResolver.staticcall(
            abi.encodeWithSelector(IERC165.supportsInterface.selector, _EXTENDED_RESOLVER_INTERFACE_ID)
        );
        bool supportsExtended = supportsCallOk && supportsData.length >= 32 && abi.decode(supportsData, (bool));

        bool callOk;
        bytes memory returnData;
        if (supportsExtended) {
            (callOk, returnData) =
                configuredResolver.staticcall(abi.encodeWithSelector(IMERAENSResolver.resolve.selector, name, data));
            require(callOk, ResolverCallFailed());
            return abi.decode(returnData, (bytes));
        }
        (callOk, returnData) = configuredResolver.staticcall(data);
        require(callOk, ResolverCallFailed());
        return returnData;
    }
}
