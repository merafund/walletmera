// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IMERAWalletLoginRegistry} from "./interfaces/IMERAWalletLoginRegistry.sol";
import {IMERAENSResolver} from "./interfaces/ens/IMERAENSResolver.sol";
import {IMERAENSResolverHooks} from "./interfaces/ens/IMERAENSResolverHooks.sol";
import {MERAWalletLoginRegistryTypes} from "./types/MERAWalletLoginRegistryTypes.sol";

/// @title MERAWalletENSResolver
/// @notice ENSIP-10 wildcard resolver for WalletMera login, service and user-created subdomains.
contract MERAWalletENSResolver is IMERAENSResolver {
    struct NameResolution {
        bytes32 node;
        address configuredResolver;
        bool resolverIsExact;
        bytes32 parentNode;
        uint256 labelsAboveParent;
        bool parentBlocked;
    }

    bytes4 private constant _LEGACY_ADDR_INTERFACE_ID = 0x3b3b57de;
    bytes4 private constant _MULTICOIN_ADDR_INTERFACE_ID = 0xf1cb7e06;
    bytes4 private constant _EXTENDED_RESOLVER_INTERFACE_ID = 0x9061b923;
    uint256 private constant _ETH_COIN_TYPE = 60;

    IMERAWalletLoginRegistry public immutable LOGIN_REGISTRY;

    mapping(bytes32 node => uint256 generation) public override addressRecordGeneration;
    mapping(bytes32 node => mapping(uint256 generation => mapping(uint256 coinType => bytes target))) private
        _addresses;

    error InvalidRegistry();
    error CanonicalRegistryOnly();
    error UnauthorizedAddressUpdate();
    error ProtectedLoginNode();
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
        return _coinAddressOf(node, coinType);
    }

    /// @inheritdoc IMERAENSResolver
    function setAddr(bytes32 node, address newAddress) external override {
        _requireAddressAuthorised(node);
        _setAddress(node, _ETH_COIN_TYPE, abi.encodePacked(newAddress));
    }

    /// @inheritdoc IMERAENSResolver
    function setAddr(bytes32 node, uint256 coinType, bytes calldata newAddress) external override {
        if (coinType == _ETH_COIN_TYPE) require(newAddress.length == 20, InvalidAddressBytes());
        _requireAddressAuthorised(node);
        _setAddress(node, coinType, newAddress);
    }

    /// @inheritdoc IMERAENSResolverHooks
    function setAddrFromRegistry(bytes32 node, address newAddress) external override {
        require(msg.sender == address(LOGIN_REGISTRY), UnauthorizedAddressUpdate());
        require(!LOGIN_REGISTRY.isLoginNode(node), ProtectedLoginNode());
        _resetAddressRecords(node);
        _setAddress(node, _ETH_COIN_TYPE, abi.encodePacked(newAddress));
    }

    /// @inheritdoc IMERAENSResolverHooks
    function syncLoginAddrFromRegistry(bytes32 node) external override {
        require(msg.sender == address(LOGIN_REGISTRY), UnauthorizedAddressUpdate());
        require(LOGIN_REGISTRY.isLoginNode(node), ProtectedLoginNode());
        _resetAddressRecords(node);
        address loginOwner = LOGIN_REGISTRY.owner(node);
        emit AddrChanged(node, loginOwner);
        emit AddressChanged(node, _ETH_COIN_TYPE, abi.encodePacked(loginOwner));
    }

    /// @inheritdoc IMERAENSResolver
    function resolve(bytes calldata name, bytes calldata data) external view override returns (bytes memory) {
        (bytes32 node, address configuredResolver, bool resolverIsExact, bytes32 directLoginHash) =
            _validatedNamehash(name);
        bytes4 selector = _validatedRequestedNode(data, node);
        if (configuredResolver != address(0) && configuredResolver != address(this)) {
            return _resolveVia(configuredResolver, name, data, resolverIsExact);
        }

        _validateLocalQuery(selector, data.length);

        if (selector == _LEGACY_ADDR_INTERFACE_ID) {
            if (directLoginHash != bytes32(0)) {
                return abi.encode(LOGIN_REGISTRY.walletByLoginHash(directLoginHash));
            }
            return abi.encode(_addressOf(node));
        }
        uint256 coinType;
        assembly ("memory-safe") {
            coinType := calldataload(add(data.offset, 36))
        }
        bytes memory resolvedAddress;
        if (directLoginHash != bytes32(0) && coinType == _ETH_COIN_TYPE) {
            resolvedAddress = abi.encodePacked(LOGIN_REGISTRY.walletByLoginHash(directLoginHash));
        } else {
            resolvedAddress = _coinAddressOf(node, coinType);
        }
        return abi.encode(resolvedAddress);
    }

    /// @inheritdoc IMERAENSResolver
    function supportsInterface(bytes4 interfaceId) external pure override returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == _LEGACY_ADDR_INTERFACE_ID
            || interfaceId == _MULTICOIN_ADDR_INTERFACE_ID || interfaceId == _EXTENDED_RESOLVER_INTERFACE_ID
            || interfaceId == type(IMERAENSResolverHooks).interfaceId;
    }

    function _addressOf(bytes32 node) private view returns (address) {
        if (LOGIN_REGISTRY.isLoginNode(node)) {
            return LOGIN_REGISTRY.owner(node);
        }
        bytes memory encoded = _addresses[node][addressRecordGeneration[node]][_ETH_COIN_TYPE];
        if (encoded.length != 20) return address(0);
        address result;
        assembly ("memory-safe") {
            result := shr(96, mload(add(encoded, 32)))
        }
        return result;
    }

    function _coinAddressOf(bytes32 node, uint256 coinType) private view returns (bytes memory) {
        if (coinType == _ETH_COIN_TYPE && LOGIN_REGISTRY.isLoginNode(node)) {
            return abi.encodePacked(LOGIN_REGISTRY.owner(node));
        }
        return _addresses[node][addressRecordGeneration[node]][coinType];
    }

    function _setAddress(bytes32 node, uint256 coinType, bytes memory newAddress) private {
        _addresses[node][addressRecordGeneration[node]][coinType] = newAddress;
        if (coinType == _ETH_COIN_TYPE) {
            address decodedAddress;
            assembly ("memory-safe") {
                decodedAddress := shr(96, mload(add(newAddress, 32)))
            }
            emit AddrChanged(node, decodedAddress);
        }
        emit AddressChanged(node, coinType, newAddress);
    }

    function _resetAddressRecords(bytes32 node) private {
        uint256 nextGeneration = addressRecordGeneration[node] + 1;
        addressRecordGeneration[node] = nextGeneration;
        emit AddressRecordsReset(node, nextGeneration);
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

    function _validatedNamehash(bytes calldata name)
        private
        view
        returns (bytes32 node, address configuredResolver, bool resolverIsExact, bytes32 directLoginHash)
    {
        bytes32[] memory labelHashes = _dnsLabelHashes(name);
        NameResolution memory resolution = _matchName(labelHashes);
        require(!resolution.parentBlocked && resolution.parentNode != bytes32(0), NameOutsideParent());

        node = resolution.node;
        configuredResolver = resolution.configuredResolver;
        resolverIsExact = resolution.resolverIsExact;
        if (
            resolution.labelsAboveParent == 1
                && LOGIN_REGISTRY.isLoginEligibleAtParent(resolution.parentNode, labelHashes[0])
        ) {
            directLoginHash = labelHashes[0];
        }
    }

    function _dnsLabelHashes(bytes calldata name) private pure returns (bytes32[] memory labelHashes) {
        uint256 labelsCount;
        uint256 offset;
        uint256 nameLength = name.length;
        require(nameLength <= 255, InvalidDNSName());
        while (true) {
            require(offset < nameLength, InvalidDNSName());
            uint256 labelLength = uint8(name[offset]);
            ++offset;
            if (labelLength == 0) {
                require(offset == nameLength, InvalidDNSName());
                break;
            }
            require(labelLength <= 63, InvalidDNSName());
            require(offset + labelLength <= nameLength, InvalidDNSName());
            ++labelsCount;
            offset += labelLength;
        }
        require(labelsCount != 0, InvalidDNSName());

        labelHashes = new bytes32[](labelsCount);
        offset = 0;
        for (uint256 i = 0; i < labelsCount; ++i) {
            uint256 labelLength = uint8(name[offset]);
            ++offset;
            labelHashes[i] = keccak256(name[offset:offset + labelLength]);
            offset += labelLength;
        }
    }

    function _matchName(bytes32[] memory labelHashes) private view returns (NameResolution memory resolution) {
        (, bytes32 pendingParentNode,,) = LOGIN_REGISTRY.pendingParentNodeChange();
        for (uint256 i = labelHashes.length; i != 0; --i) {
            resolution.node = keccak256(abi.encodePacked(resolution.node, labelHashes[i - 1]));
            MERAWalletLoginRegistryTypes.ParentNodeStatus status = LOGIN_REGISTRY.parentNodeStatus(resolution.node);
            bool knownParent = status != MERAWalletLoginRegistryTypes.ParentNodeStatus.Unsupported
                || resolution.node == pendingParentNode;
            if (knownParent) {
                resolution.parentBlocked = !LOGIN_REGISTRY.isSupportedParentNode(resolution.node);
                resolution.parentNode = resolution.parentBlocked ? bytes32(0) : resolution.node;
                resolution.labelsAboveParent = i - 1;
                resolution.configuredResolver =
                    resolution.parentBlocked ? address(0) : LOGIN_REGISTRY.resolver(resolution.node);
                resolution.resolverIsExact = !resolution.parentBlocked && i == 1;
            } else if (resolution.parentNode != bytes32(0)) {
                address candidate = LOGIN_REGISTRY.resolver(resolution.node);
                if (candidate != address(0)) {
                    resolution.configuredResolver = candidate;
                    resolution.resolverIsExact = i == 1;
                }
            }
        }
    }

    function _validatedRequestedNode(bytes calldata data, bytes32 node) private pure returns (bytes4 selector) {
        require(data.length >= 36, InvalidResolveData());
        bytes32 requestedNode;
        assembly ("memory-safe") {
            selector := calldataload(data.offset)
            requestedNode := calldataload(add(data.offset, 4))
        }
        require(requestedNode == node, InvalidResolveData());
    }

    function _validateLocalQuery(bytes4 selector, uint256 dataLength) private pure {
        if (selector == _LEGACY_ADDR_INTERFACE_ID) require(dataLength == 36, InvalidResolveData());
        else if (selector == _MULTICOIN_ADDR_INTERFACE_ID) require(dataLength == 68, InvalidResolveData());
        else revert UnsupportedResolverProfile();
    }

    function _resolveVia(address configuredResolver, bytes calldata name, bytes calldata data, bool resolverIsExact)
        private
        view
        returns (bytes memory result)
    {
        (bool supportsCallOk, bytes memory supportsData) = configuredResolver.staticcall(
            abi.encodeWithSelector(IERC165.supportsInterface.selector, _EXTENDED_RESOLVER_INTERFACE_ID)
        );
        bool supportsExtended;
        if (supportsCallOk && supportsData.length >= 32) {
            uint256 supportsWord;
            assembly ("memory-safe") {
                supportsWord := mload(add(supportsData, 32))
            }
            supportsExtended = supportsWord == 1;
        }

        bool callOk;
        bytes memory returnData;
        if (supportsExtended) {
            (callOk, returnData) =
                configuredResolver.staticcall(abi.encodeWithSelector(IMERAENSResolver.resolve.selector, name, data));
            require(callOk, ResolverCallFailed());
            return abi.decode(returnData, (bytes));
        }
        require(resolverIsExact, UnsupportedResolverProfile());
        (callOk, returnData) = configuredResolver.staticcall(data);
        require(callOk, ResolverCallFailed());
        return returnData;
    }
}
