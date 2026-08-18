// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Script, console2} from "forge-std/Script.sol";
import {IENSRegistry} from "../src/interfaces/ens/IENSRegistry.sol";
import {IMERAWalletLoginRegistry} from "../src/interfaces/IMERAWalletLoginRegistry.sol";
import {MERAWalletLoginRegistryTypes} from "../src/types/MERAWalletLoginRegistryTypes.sol";
import {IMERAENSResolverHooks} from "../src/interfaces/ens/IMERAENSResolverHooks.sol";

interface IMERAENSResolverConfiguration {
    function LOGIN_REGISTRY() external view returns (IMERAWalletLoginRegistry);
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}

interface IENSNameWrapper {
    function ownerOf(uint256 tokenId) external view returns (address);
    function canModifyName(bytes32 node, address operator) external view returns (bool);
    function setResolver(bytes32 node, address resolver) external;
}

/// @notice Connects an existing unwrapped or wrapped ENS parent to the WalletMera wildcard resolver.
contract SetupMERAENSParent is Script {
    error InvalidAddress();
    error InvalidParentNode();
    error NameWrapperRequired();
    error UnauthorizedParentManager(address manager, address caller);
    error ResolverRegistryMismatch();
    error ResolverParentMismatch();
    error ResolverNotCanonical();
    error ResolverNotDefault();
    error ResolverNotENSIP10();
    error ResolverMissingHooks();
    error ResolverSetupFailed();
    error ParentActivationFailed();

    function run() external {
        _run(false);
    }

    /// @notice Reapplies the external ENS resolver and executes a matured parent activation.
    function runAndExecute() external {
        _run(true);
    }

    function _run(bool executeChange) private {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        IENSRegistry ensRegistry = IENSRegistry(vm.envAddress("ENS_REGISTRY_ADDRESS"));
        bytes32 parentNode = vm.envBytes32("WALLET_MERA_ENS_PARENT_NODE");
        address meraResolver = vm.envAddress("WALLET_MERA_ENS_RESOLVER_ADDRESS");
        address nameWrapperAddress = vm.envOr("ENS_NAME_WRAPPER_ADDRESS", address(0));

        _runConfigured(executeChange, deployerPrivateKey, ensRegistry, parentNode, meraResolver, nameWrapperAddress);
    }

    function _runConfigured(
        bool executeChange,
        uint256 deployerPrivateKey,
        IENSRegistry ensRegistry,
        bytes32 parentNode,
        address meraResolver,
        address nameWrapperAddress
    ) internal {
        address deployer = vm.addr(deployerPrivateKey);

        require(address(ensRegistry).code.length != 0 && meraResolver.code.length != 0, InvalidAddress());
        require(parentNode != bytes32(0), InvalidParentNode());
        vm.startBroadcast(deployerPrivateKey);
        IMERAWalletLoginRegistry loginRegistry =
            _configure(ensRegistry, parentNode, meraResolver, nameWrapperAddress, deployer);
        if (executeChange) {
            _execute(ensRegistry, parentNode, meraResolver, loginRegistry);
        }
        vm.stopBroadcast();

        console2.log("ENS registry:", address(ensRegistry));
        console2.logBytes32(parentNode);
        console2.log("WalletMera resolver:", meraResolver);
    }

    function _configure(
        IENSRegistry ensRegistry,
        bytes32 parentNode,
        address meraResolver,
        address nameWrapperAddress,
        address deployer
    ) internal returns (IMERAWalletLoginRegistry loginRegistry) {
        loginRegistry = _validateResolver(parentNode, meraResolver);
        address registryOwner = ensRegistry.owner(parentNode);
        if (registryOwner == nameWrapperAddress && nameWrapperAddress != address(0)) {
            IENSNameWrapper nameWrapper = IENSNameWrapper(nameWrapperAddress);
            address wrappedOwner = nameWrapper.ownerOf(uint256(parentNode));
            require(nameWrapper.canModifyName(parentNode, deployer), UnauthorizedParentManager(wrappedOwner, deployer));
            nameWrapper.setResolver(parentNode, meraResolver);
        } else {
            require(registryOwner != address(0), NameWrapperRequired());
            require(
                deployer == registryOwner || ensRegistry.isApprovedForAll(registryOwner, deployer),
                UnauthorizedParentManager(registryOwner, deployer)
            );
            ensRegistry.setResolver(parentNode, meraResolver);
        }
        require(ensRegistry.resolver(parentNode) == meraResolver, ResolverSetupFailed());
    }

    function _execute(
        IENSRegistry ensRegistry,
        bytes32 parentNode,
        address meraResolver,
        IMERAWalletLoginRegistry loginRegistry
    ) internal {
        require(ensRegistry.resolver(parentNode) == meraResolver, ResolverSetupFailed());
        (MERAWalletLoginRegistryTypes.ParentNodeChangeKind kind, bytes32 pendingNode,,) =
            loginRegistry.pendingParentNodeChange();
        require(
            kind == MERAWalletLoginRegistryTypes.ParentNodeChangeKind.Activate && pendingNode == parentNode,
            ResolverParentMismatch()
        );
        loginRegistry.executeParentNodeChange();
        require(loginRegistry.parentNode() == parentNode, ParentActivationFailed());
    }

    function _validateResolver(bytes32 parentNode, address meraResolver)
        internal
        view
        returns (IMERAWalletLoginRegistry loginRegistry)
    {
        require(meraResolver.code.length != 0, InvalidAddress());
        IMERAENSResolverConfiguration resolver = IMERAENSResolverConfiguration(meraResolver);
        require(resolver.supportsInterface(0x9061b923), ResolverNotENSIP10());
        require(resolver.supportsInterface(type(IMERAENSResolverHooks).interfaceId), ResolverMissingHooks());
        loginRegistry = resolver.LOGIN_REGISTRY();
        require(address(loginRegistry).code.length != 0, ResolverRegistryMismatch());
        bool supported = loginRegistry.isSupportedParentNode(parentNode);
        if (!supported) {
            (MERAWalletLoginRegistryTypes.ParentNodeChangeKind kind, bytes32 pendingNode,,) =
                loginRegistry.pendingParentNodeChange();
            require(
                kind == MERAWalletLoginRegistryTypes.ParentNodeChangeKind.Activate && pendingNode == parentNode,
                ResolverParentMismatch()
            );
        }
        require(
            loginRegistry.REGISTRY_MODE() == MERAWalletLoginRegistryTypes.RegistryMode.Canonical, ResolverNotCanonical()
        );
        require(loginRegistry.defaultResolver() == meraResolver, ResolverNotDefault());
    }
}
