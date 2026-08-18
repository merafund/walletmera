// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {Script, console2} from "forge-std/Script.sol";
import {BaseMERAWallet} from "../src/BaseMERAWallet.sol";
import {MERACrossChainDeployer} from "../src/MERACrossChainDeployer.sol";
import {MERALoginSignatureVerifier} from "../src/MERALoginSignatureVerifier.sol";
import {MERAWalletLoginRegistry} from "../src/MERAWalletLoginRegistry.sol";
import {MERAWalletENSResolver} from "../src/MERAWalletENSResolver.sol";
import {MERAWalletMetaProxyCloneFactory} from "../src/MERAWalletMetaProxyCloneFactory.sol";
import {MERACrossChainDeploymentConstants} from "../src/constants/MERACrossChainDeploymentConstants.sol";
import {MERAWalletConstants} from "../src/constants/MERAWalletConstants.sol";
import {MERAWalletLoginRegistryTypes} from "../src/types/MERAWalletLoginRegistryTypes.sol";
import {IMERAENSResolverHooks} from "../src/interfaces/ens/IMERAENSResolverHooks.sol";

/// @notice Deterministically deploys and configures the complete canonical cross-chain WalletMera stack.
contract DeployMERAWalletStack is Script {
    error UnsupportedChain(uint256 chainId);
    error DeterministicCreate2DeployerUnavailable();
    error CrossChainDeployerBootstrapFailed();
    error InvalidGovernance();
    error CrossChainDeployerOwnerMismatch(address expected, address actual);
    error ComponentInitCodeHashMismatch(bytes32 salt, bytes32 expected, bytes32 actual);
    error RegistryOwnerMismatch(address expected, address actual);
    error RegistryModeMismatch(
        MERAWalletLoginRegistryTypes.RegistryMode expected, MERAWalletLoginRegistryTypes.RegistryMode actual
    );
    error WalletImplementationCodeHashMismatch(bytes32 expected, bytes32 actual);
    error VerifierAuthorizerMismatch(address expected, address actual);
    error FactoryImplementationMismatch(address expected, address actual);
    error FactoryRegistryMismatch(address expected, address actual);
    error FactoryWalletNamespaceMismatch(bytes32 expected, bytes32 actual);
    error RegistryParentNodeMismatch(bytes32 expected, bytes32 actual);
    error RegistryResolverInvalid(address resolver);
    error RegistryVerifierInvalid(address verifier);
    error ResolverRegistryMismatch(address expected, address actual);

    struct DeploymentState {
        address deployer;
        address governance;
        address authorizer;
        MERAWalletLoginRegistryTypes.RegistryMode registryMode;
        bytes32 walletNamespace;
        bytes32 parentNode;
        address serviceOperator;
        MERACrossChainDeployer crossChainDeployer;
        BaseMERAWallet implementation;
        MERAWalletLoginRegistry registry;
        MERAWalletENSResolver ensResolver;
        MERAWalletMetaProxyCloneFactory factory;
        MERALoginSignatureVerifier verifier;
    }

    function run()
        external
        returns (
            BaseMERAWallet,
            MERAWalletLoginRegistry,
            MERAWalletMetaProxyCloneFactory,
            MERALoginSignatureVerifier,
            MERAWalletENSResolver
        )
    {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        DeploymentState memory deployment;
        deployment.deployer = vm.addr(deployerPrivateKey);
        deployment.authorizer = vm.envAddress("WALLET_MERA_LOGIN_AUTHORIZER_ADDRESS");
        deployment.governance = vm.envOr("WALLET_MERA_GOVERNANCE_ADDRESS", deployment.deployer);
        deployment.serviceOperator = vm.envOr("WALLET_MERA_SERVICE_OPERATOR_ADDRESS", address(0));
        deployment.parentNode = vm.envBytes32("WALLET_MERA_INITIAL_ENS_PARENT_NODE");
        require(deployment.governance != address(0), InvalidGovernance());
        deployment.registryMode = registryModeForChain(block.chainid);
        deployment.walletNamespace = walletNamespaceForChain(block.chainid);

        vm.startBroadcast(deployerPrivateKey);

        deployment.crossChainDeployer = _crossChainDeployer(deployment.deployer);
        deployment.implementation = BaseMERAWallet(
            payable(_deployIfMissing(
                    deployment.crossChainDeployer,
                    MERACrossChainDeploymentConstants.WALLET_IMPLEMENTATION_SALT,
                    abi.encodePacked(
                        type(BaseMERAWallet).creationCode,
                        abi.encode(address(1), address(2), address(3), address(0), address(0))
                    )
                ))
        );
        deployment.registry = MERAWalletLoginRegistry(
            payable(_deployIfMissing(
                    deployment.crossChainDeployer,
                    MERACrossChainDeploymentConstants.LOGIN_REGISTRY_SALT,
                    abi.encodePacked(
                        type(MERAWalletLoginRegistry).creationCode,
                        abi.encode(
                            deployment.deployer,
                            deployment.registryMode,
                            deployment.parentNode,
                            deployment.serviceOperator
                        )
                    )
                ))
        );
        deployment.ensResolver = _deployResolver(deployment.crossChainDeployer, deployment.registry);
        deployment.verifier = MERALoginSignatureVerifier(
            _deployIfMissing(
                deployment.crossChainDeployer,
                MERACrossChainDeploymentConstants.LOGIN_VERIFIER_SALT,
                abi.encodePacked(type(MERALoginSignatureVerifier).creationCode, abi.encode(deployment.authorizer))
            )
        );
        deployment.factory = _deployFactory(
            deployment.crossChainDeployer, deployment.implementation, deployment.registry, deployment.walletNamespace
        );

        if (deployment.registry.authorizationVerifier() == address(0)) {
            if (deployment.registry.owner() == deployment.deployer) {
                deployment.registry.setAuthorizationVerifier(address(deployment.verifier));
            }
        }
        if (deployment.registry.defaultResolver() == address(0)) {
            require(
                deployment.registry.owner() == deployment.deployer,
                RegistryOwnerMismatch(deployment.deployer, deployment.registry.owner())
            );
            deployment.registry.setDefaultResolver(address(deployment.ensResolver));
        }
        if (!deployment.registry.isFactory(address(deployment.factory))) {
            require(
                deployment.registry.owner() == deployment.deployer,
                RegistryOwnerMismatch(deployment.deployer, deployment.registry.owner())
            );
            deployment.registry.addFactory(address(deployment.factory));
        }
        _validateStack(deployment);
        if (deployment.governance != deployment.deployer) {
            if (
                deployment.registry.REGISTRY_MODE() == MERAWalletLoginRegistryTypes.RegistryMode.Canonical
                    && deployment.registry.owner(deployment.parentNode) == deployment.deployer
            ) {
                deployment.registry.setOwner(deployment.parentNode, deployment.governance);
            }
            if (deployment.registry.owner() == deployment.deployer) {
                deployment.registry.transferOwnership(deployment.governance);
            }
            if (deployment.crossChainDeployer.owner() == deployment.deployer) {
                deployment.crossChainDeployer.transferOwnership(deployment.governance);
            }
        }

        _validateOwners(deployment.governance, deployment.crossChainDeployer, deployment.registry);

        vm.stopBroadcast();

        _logDeployment(deployment);
        return (
            deployment.implementation,
            deployment.registry,
            deployment.factory,
            deployment.verifier,
            deployment.ensResolver
        );
    }

    /// @notice Returns the immutable registry mode for a supported deployment chain.
    function registryModeForChain(uint256 chainId) public pure returns (MERAWalletLoginRegistryTypes.RegistryMode) {
        if (chainId == 1 || chainId == 11_155_111 || chainId == 31_337) {
            return MERAWalletLoginRegistryTypes.RegistryMode.Canonical;
        }
        if (chainId == 56 || chainId == 137 || chainId == 8_453 || chainId == 42_161 || chainId == 80_002) {
            return MERAWalletLoginRegistryTypes.RegistryMode.Satellite;
        }
        revert UnsupportedChain(chainId);
    }

    /// @notice Returns the versioned account namespace shared by one deterministic network group.
    function walletNamespaceForChain(uint256 chainId) public pure returns (bytes32) {
        if (chainId == 1 || chainId == 56 || chainId == 137 || chainId == 8_453 || chainId == 42_161) {
            return MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE;
        }
        if (chainId == 80_002 || chainId == 11_155_111) {
            return MERACrossChainDeploymentConstants.TESTNET_WALLET_NAMESPACE;
        }
        if (chainId == 31_337) {
            return MERACrossChainDeploymentConstants.LOCAL_WALLET_NAMESPACE;
        }
        revert UnsupportedChain(chainId);
    }

    function _crossChainDeployer(address deployer) private returns (MERACrossChainDeployer crossChainDeployer) {
        bytes memory initCode = abi.encodePacked(type(MERACrossChainDeployer).creationCode, abi.encode(deployer));
        address predicted = Create2.computeAddress(
            MERACrossChainDeploymentConstants.CROSS_CHAIN_DEPLOYER_SALT,
            keccak256(initCode),
            MERAWalletConstants.DETERMINISTIC_CREATE2_DEPLOYER
        );

        if (predicted.code.length == 0) {
            require(
                MERAWalletConstants.DETERMINISTIC_CREATE2_DEPLOYER.code.length != 0,
                DeterministicCreate2DeployerUnavailable()
            );
            (bool ok,) = MERAWalletConstants.DETERMINISTIC_CREATE2_DEPLOYER
                .call(abi.encodePacked(MERACrossChainDeploymentConstants.CROSS_CHAIN_DEPLOYER_SALT, initCode));
            require(ok && predicted.code.length != 0, CrossChainDeployerBootstrapFailed());
        }

        crossChainDeployer = MERACrossChainDeployer(predicted);
    }

    function _deployIfMissing(MERACrossChainDeployer deployer, bytes32 salt, bytes memory initCode)
        private
        returns (address component)
    {
        bytes32 expectedInitCodeHash = keccak256(initCode);
        component = deployer.predict(salt);
        if (component.code.length == 0) {
            component = deployer.deploy(salt, initCode);
        }
        bytes32 actualInitCodeHash = deployer.initCodeHashBySalt(salt);
        require(
            actualInitCodeHash == expectedInitCodeHash,
            ComponentInitCodeHashMismatch(salt, expectedInitCodeHash, actualInitCodeHash)
        );
    }

    function _deployResolver(MERACrossChainDeployer deployer, MERAWalletLoginRegistry registry)
        private
        returns (MERAWalletENSResolver)
    {
        bytes memory initCode =
            abi.encodePacked(type(MERAWalletENSResolver).creationCode, abi.encode(address(registry)));
        return MERAWalletENSResolver(
            _deployIfMissing(deployer, MERACrossChainDeploymentConstants.ENS_RESOLVER_SALT, initCode)
        );
    }

    function _deployFactory(
        MERACrossChainDeployer deployer,
        BaseMERAWallet implementation,
        MERAWalletLoginRegistry registry,
        bytes32 walletNamespace
    ) private returns (MERAWalletMetaProxyCloneFactory) {
        bytes memory initCode = abi.encodePacked(
            type(MERAWalletMetaProxyCloneFactory).creationCode,
            abi.encode(address(implementation), address(registry), walletNamespace)
        );
        return MERAWalletMetaProxyCloneFactory(
            _deployIfMissing(deployer, MERACrossChainDeploymentConstants.WALLET_FACTORY_SALT, initCode)
        );
    }

    function _validateStack(DeploymentState memory deployment) private view {
        address crossChainDeployerOwner = deployment.crossChainDeployer.owner();
        require(
            crossChainDeployerOwner == deployment.deployer || crossChainDeployerOwner == deployment.governance,
            CrossChainDeployerOwnerMismatch(deployment.governance, crossChainDeployerOwner)
        );
        address registryOwner = deployment.registry.owner();
        require(
            registryOwner == deployment.deployer || registryOwner == deployment.governance,
            RegistryOwnerMismatch(deployment.governance, registryOwner)
        );
        require(
            deployment.registry.REGISTRY_MODE() == deployment.registryMode,
            RegistryModeMismatch(deployment.registryMode, deployment.registry.REGISTRY_MODE())
        );
        require(
            deployment.registry.parentNodeActivationEpoch(deployment.parentNode) == 1,
            RegistryParentNodeMismatch(deployment.parentNode, deployment.registry.parentNode())
        );
        address activeVerifier = deployment.registry.authorizationVerifier();
        require(
            activeVerifier == address(0) || activeVerifier.code.length != 0, RegistryVerifierInvalid(activeVerifier)
        );
        address activeResolver = deployment.registry.defaultResolver();
        require(activeResolver.code.length != 0, RegistryResolverInvalid(activeResolver));
        MERAWalletENSResolver configuredResolver = MERAWalletENSResolver(activeResolver);
        require(
            address(configuredResolver.LOGIN_REGISTRY()) == address(deployment.registry)
                && configuredResolver.supportsInterface(0x9061b923)
                && configuredResolver.supportsInterface(type(IMERAENSResolverHooks).interfaceId),
            RegistryResolverInvalid(activeResolver)
        );
        require(
            address(deployment.ensResolver.LOGIN_REGISTRY()) == address(deployment.registry),
            ResolverRegistryMismatch(address(deployment.registry), address(deployment.ensResolver.LOGIN_REGISTRY()))
        );
        bytes32 expectedImplementationCodeHash = keccak256(type(BaseMERAWallet).runtimeCode);
        require(
            address(deployment.implementation).codehash == expectedImplementationCodeHash,
            WalletImplementationCodeHashMismatch(
                expectedImplementationCodeHash, address(deployment.implementation).codehash
            )
        );
        require(
            deployment.verifier.AUTHORIZER() == deployment.authorizer,
            VerifierAuthorizerMismatch(deployment.authorizer, deployment.verifier.AUTHORIZER())
        );
        require(
            deployment.factory.WALLET_IMPLEMENTATION() == address(deployment.implementation),
            FactoryImplementationMismatch(
                address(deployment.implementation), deployment.factory.WALLET_IMPLEMENTATION()
            )
        );
        require(
            address(deployment.factory.LOGIN_REGISTRY()) == address(deployment.registry),
            FactoryRegistryMismatch(address(deployment.registry), address(deployment.factory.LOGIN_REGISTRY()))
        );
        require(
            deployment.factory.WALLET_NAMESPACE() == deployment.walletNamespace,
            FactoryWalletNamespaceMismatch(deployment.walletNamespace, deployment.factory.WALLET_NAMESPACE())
        );
    }

    function _validateOwners(
        address expectedOwner,
        MERACrossChainDeployer crossChainDeployer,
        MERAWalletLoginRegistry registry
    ) private view {
        require(
            crossChainDeployer.owner() == expectedOwner,
            CrossChainDeployerOwnerMismatch(expectedOwner, crossChainDeployer.owner())
        );
        require(registry.owner() == expectedOwner, RegistryOwnerMismatch(expectedOwner, registry.owner()));
        require(registry.owner(registry.parentNode()) != address(0), RegistryOwnerMismatch(expectedOwner, address(0)));
    }

    function _logDeployment(DeploymentState memory deployment) private pure {
        console2.log("Deployer:", deployment.deployer);
        console2.log("Governance:", deployment.governance);
        console2.log("Login authorizer:", deployment.authorizer);
        console2.log("Registry mode:", uint256(deployment.registryMode));
        console2.logBytes32(deployment.walletNamespace);
        console2.logBytes32(deployment.parentNode);
        console2.log("Service operator:", deployment.serviceOperator);
        console2.log("MERACrossChainDeployer:", address(deployment.crossChainDeployer));
        console2.log("BaseMERAWallet implementation:", address(deployment.implementation));
        console2.log("MERAWalletLoginRegistry:", address(deployment.registry));
        console2.log("MERAWalletENSResolver:", address(deployment.ensResolver));
        console2.log("MERAWalletMetaProxyCloneFactory:", address(deployment.factory));
        console2.log("MERALoginSignatureVerifier:", address(deployment.verifier));
    }
}
