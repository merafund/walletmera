// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Script, console2} from "forge-std/Script.sol";
import {IENSRegistry} from "../src/interfaces/ens/IENSRegistry.sol";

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

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        IENSRegistry ensRegistry = IENSRegistry(vm.envAddress("ENS_REGISTRY_ADDRESS"));
        bytes32 parentNode = vm.envBytes32("WALLET_MERA_ENS_PARENT_NODE");
        address meraResolver = vm.envAddress("WALLET_MERA_ENS_RESOLVER_ADDRESS");
        address nameWrapperAddress = vm.envOr("ENS_NAME_WRAPPER_ADDRESS", address(0));

        require(address(ensRegistry).code.length != 0 && meraResolver.code.length != 0, InvalidAddress());
        require(parentNode != bytes32(0), InvalidParentNode());

        vm.startBroadcast(deployerPrivateKey);
        _configure(ensRegistry, parentNode, meraResolver, nameWrapperAddress, deployer);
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
    ) internal {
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
    }
}
