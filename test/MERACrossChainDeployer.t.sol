// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Test} from "forge-std/Test.sol";
import {DeployMERAWalletStack} from "../script/DeployMERAWalletStack.s.sol";
import {BaseMERAWallet} from "../src/BaseMERAWallet.sol";
import {MERACrossChainDeployer} from "../src/MERACrossChainDeployer.sol";
import {MERALoginSignatureVerifier} from "../src/MERALoginSignatureVerifier.sol";
import {MERAWalletLoginRegistry} from "../src/MERAWalletLoginRegistry.sol";
import {MERAWalletENSResolver} from "../src/MERAWalletENSResolver.sol";
import {MERAWalletMetaProxyCloneFactory} from "../src/MERAWalletMetaProxyCloneFactory.sol";
import {MERACrossChainDeploymentConstants} from "../src/constants/MERACrossChainDeploymentConstants.sol";
import {MERAWalletLoginRegistryTypes} from "../src/types/MERAWalletLoginRegistryTypes.sol";
import {MERAWalletConstants} from "../src/constants/MERAWalletConstants.sol";

contract CrossChainDeploymentTarget {
    uint256 public immutable VALUE;

    constructor(uint256 value) {
        VALUE = value;
    }
}

contract SingletonCreate2FactoryMock {
    fallback() external payable {
        assembly ("memory-safe") {
            let initCodeLength := sub(calldatasize(), 32)
            calldatacopy(0, 32, initCodeLength)
            let deployed := create2(callvalue(), 0, initCodeLength, calldataload(0))
            if iszero(deployed) { revert(0, 0) }
            mstore(0, deployed)
            return(12, 20)
        }
    }
}

contract MERACrossChainDeployerTest is Test {
    struct StackAddresses {
        address implementation;
        address registry;
        address ensResolver;
        address verifier;
        address factory;
        address wallet;
    }

    MERACrossChainDeployer internal deployer;
    address internal authorizer = address(0xA11CE);

    function setUp() public {
        deployer = new MERACrossChainDeployer(address(this));
    }

    function testDeploysAtPredictedAddress() public {
        bytes32 salt = keccak256("target");
        bytes memory initCode = abi.encodePacked(type(CrossChainDeploymentTarget).creationCode, abi.encode(uint256(42)));
        address predicted = deployer.predict(salt);

        address deployed = deployer.deploy(salt, initCode);

        assertEq(deployed, predicted);
        assertEq(CrossChainDeploymentTarget(deployed).VALUE(), 42);
        assertEq(deployer.initCodeHashBySalt(salt), keccak256(initCode));
    }

    function testRejectsUnauthorizedDeployment() public {
        address attacker = address(0xBAD);
        vm.prank(attacker);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, attacker));
        deployer.deploy(keccak256("target"), type(CrossChainDeploymentTarget).creationCode);
    }

    function testRejectsEmptyInitCode() public {
        vm.expectRevert(MERACrossChainDeployer.EmptyInitCode.selector);
        deployer.deploy(keccak256("target"), "");
    }

    function testRejectsDuplicateSalt() public {
        bytes32 salt = keccak256("target");
        bytes memory initCode = abi.encodePacked(type(CrossChainDeploymentTarget).creationCode, abi.encode(uint256(1)));
        address predicted = deployer.predict(salt);
        deployer.deploy(salt, initCode);

        vm.expectRevert(abi.encodeWithSelector(MERACrossChainDeployer.ComponentAlreadyDeployed.selector, predicted));
        deployer.deploy(salt, initCode);
    }

    function testCanonicalAndSatelliteStacksHaveTheSameAddresses() public {
        uint256 snapshot = vm.snapshotState();
        StackAddresses memory canonical = _deployStack(
            MERAWalletLoginRegistryTypes.RegistryMode.Canonical,
            MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE
        );
        assertEq(
            uint256(MERAWalletLoginRegistry(payable(canonical.registry)).REGISTRY_MODE()),
            uint256(MERAWalletLoginRegistryTypes.RegistryMode.Canonical)
        );

        assertTrue(vm.revertToState(snapshot));
        vm.chainId(137);
        StackAddresses memory satellite = _deployStack(
            MERAWalletLoginRegistryTypes.RegistryMode.Satellite,
            MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE
        );
        assertEq(
            uint256(MERAWalletLoginRegistry(payable(satellite.registry)).REGISTRY_MODE()),
            uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite)
        );

        assertEq(satellite.implementation, canonical.implementation);
        assertEq(satellite.registry, canonical.registry);
        assertEq(satellite.ensResolver, canonical.ensResolver);
        assertEq(satellite.verifier, canonical.verifier);
        assertEq(satellite.factory, canonical.factory);
        assertEq(satellite.wallet, canonical.wallet);
    }

    function testDifferentNetworkGroupsUseDifferentWalletAddresses() public {
        uint256 snapshot = vm.snapshotState();
        StackAddresses memory mainnet = _deployStack(
            MERAWalletLoginRegistryTypes.RegistryMode.Canonical,
            MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE
        );

        assertTrue(vm.revertToState(snapshot));
        StackAddresses memory testnet = _deployStack(
            MERAWalletLoginRegistryTypes.RegistryMode.Canonical,
            MERACrossChainDeploymentConstants.TESTNET_WALLET_NAMESPACE
        );

        assertEq(testnet.factory, mainnet.factory);
        assertNotEq(testnet.wallet, mainnet.wallet);
    }

    function testChangedDeploymentArtifactsUseNewSaltsWithoutRotatingCompatibleImplementation() public {
        bytes32 legacyRegistrySalt = keccak256("WalletMera.LoginRegistry.v3");
        bytes32 legacyFactorySalt = keccak256("WalletMera.MetaProxyCloneFactory.v3");
        bytes memory legacyInitCode =
            abi.encodePacked(type(CrossChainDeploymentTarget).creationCode, abi.encode(uint256(2)));

        {
            bytes32 legacyVerifierSalt = keccak256("WalletMera.LoginSignatureVerifier.v2");
            bytes memory upgradedVerifierInitCode =
                abi.encodePacked(type(MERALoginSignatureVerifier).creationCode, abi.encode(authorizer));
            bytes memory legacyVerifierInitCode = abi.encodePacked(
                _withDifferentMetadata(type(MERALoginSignatureVerifier).creationCode), abi.encode(authorizer)
            );
            bytes32 legacyVerifierInitCodeHash = keccak256(legacyVerifierInitCode);
            bytes32 upgradedVerifierInitCodeHash = keccak256(upgradedVerifierInitCode);
            address legacyVerifier = deployer.deploy(legacyVerifierSalt, legacyVerifierInitCode);
            address upgradedVerifier =
                deployer.deploy(MERACrossChainDeploymentConstants.LOGIN_VERIFIER_SALT, upgradedVerifierInitCode);

            assertNotEq(upgradedVerifier, legacyVerifier);
            assertNotEq(legacyVerifierInitCodeHash, upgradedVerifierInitCodeHash);
            assertEq(MERALoginSignatureVerifier(legacyVerifier).AUTHORIZER(), authorizer);
            assertEq(MERALoginSignatureVerifier(upgradedVerifier).AUTHORIZER(), authorizer);
            assertEq(deployer.initCodeHashBySalt(legacyVerifierSalt), legacyVerifierInitCodeHash);
            assertEq(
                deployer.initCodeHashBySalt(MERACrossChainDeploymentConstants.LOGIN_VERIFIER_SALT),
                upgradedVerifierInitCodeHash
            );
            assertEq(deployer.predict(MERACrossChainDeploymentConstants.LOGIN_VERIFIER_SALT), upgradedVerifier);
        }

        address implementation = deployer.deploy(
            MERACrossChainDeploymentConstants.WALLET_IMPLEMENTATION_SALT,
            abi.encodePacked(
                type(BaseMERAWallet).creationCode,
                abi.encode(address(1), address(2), address(3), address(0), address(0))
            )
        );
        address legacyRegistry = deployer.deploy(legacyRegistrySalt, legacyInitCode);
        address legacyFactory = deployer.deploy(legacyFactorySalt, legacyInitCode);
        address upgradedRegistry = deployer.deploy(
            MERACrossChainDeploymentConstants.LOGIN_REGISTRY_SALT,
            abi.encodePacked(
                type(MERAWalletLoginRegistry).creationCode,
                abi.encode(
                    address(this),
                    MERAWalletLoginRegistryTypes.RegistryMode.Canonical,
                    keccak256("walletmera.eth"),
                    address(0)
                )
            )
        );
        address ensResolver = deployer.deploy(
            MERACrossChainDeploymentConstants.ENS_RESOLVER_SALT,
            abi.encodePacked(type(MERAWalletENSResolver).creationCode, abi.encode(upgradedRegistry))
        );
        address upgradedFactory = deployer.deploy(
            MERACrossChainDeploymentConstants.WALLET_FACTORY_SALT,
            abi.encodePacked(
                type(MERAWalletMetaProxyCloneFactory).creationCode,
                abi.encode(implementation, upgradedRegistry, MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE)
            )
        );

        assertNotEq(upgradedRegistry, legacyRegistry);
        assertNotEq(upgradedFactory, legacyFactory);
        assertEq(deployer.predict(MERACrossChainDeploymentConstants.WALLET_IMPLEMENTATION_SALT), implementation);
        assertEq(deployer.predict(MERACrossChainDeploymentConstants.ENS_RESOLVER_SALT), ensResolver);
        assertEq(MERACrossChainDeploymentConstants.LOGIN_REGISTRY_SALT, keccak256("WalletMera.LoginRegistry.v5"));
        assertEq(MERACrossChainDeploymentConstants.ENS_RESOLVER_SALT, keccak256("WalletMera.ENSResolver.v2"));
        assertEq(
            MERACrossChainDeploymentConstants.WALLET_FACTORY_SALT, keccak256("WalletMera.MetaProxyCloneFactory.v5")
        );
        assertEq(
            MERACrossChainDeploymentConstants.WALLET_IMPLEMENTATION_SALT, keccak256("WalletMera.BaseMERAWallet.v2")
        );
        assertEq(
            MERACrossChainDeploymentConstants.LOGIN_VERIFIER_SALT, keccak256("WalletMera.LoginSignatureVerifier.v4")
        );
        assertEq(MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE, keccak256("WalletMera.Account.mainnet.v2"));
        assertEq(MERACrossChainDeploymentConstants.TESTNET_WALLET_NAMESPACE, keccak256("WalletMera.Account.testnet.v2"));
        assertEq(MERACrossChainDeploymentConstants.LOCAL_WALLET_NAMESPACE, keccak256("WalletMera.Account.local.v2"));
    }

    function testRegistryModeMapping() public {
        DeployMERAWalletStack script = new DeployMERAWalletStack();

        assertEq(uint256(script.registryModeForChain(1)), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Canonical));
        assertEq(
            uint256(script.registryModeForChain(11_155_111)),
            uint256(MERAWalletLoginRegistryTypes.RegistryMode.Canonical)
        );
        assertEq(
            uint256(script.registryModeForChain(31_337)), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Canonical)
        );
        assertEq(uint256(script.registryModeForChain(56)), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite));
        assertEq(
            uint256(script.registryModeForChain(137)), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite)
        );
        assertEq(
            uint256(script.registryModeForChain(8_453)), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite)
        );
        assertEq(
            uint256(script.registryModeForChain(42_161)), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite)
        );
        assertEq(
            uint256(script.registryModeForChain(80_002)), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite)
        );

        assertEq(script.walletNamespaceForChain(1), MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE);
        assertEq(script.walletNamespaceForChain(137), MERACrossChainDeploymentConstants.MAINNET_WALLET_NAMESPACE);
        assertEq(script.walletNamespaceForChain(11_155_111), MERACrossChainDeploymentConstants.TESTNET_WALLET_NAMESPACE);
        assertEq(script.walletNamespaceForChain(80_002), MERACrossChainDeploymentConstants.TESTNET_WALLET_NAMESPACE);
        assertEq(script.walletNamespaceForChain(31_337), MERACrossChainDeploymentConstants.LOCAL_WALLET_NAMESPACE);

        vm.expectRevert(abi.encodeWithSelector(DeployMERAWalletStack.UnsupportedChain.selector, uint256(999)));
        script.registryModeForChain(999);
        vm.expectRevert(abi.encodeWithSelector(DeployMERAWalletStack.UnsupportedChain.selector, uint256(999)));
        script.walletNamespaceForChain(999);
    }

    function testDeploymentScriptRerunToleratesGovernanceENSRotations() public {
        uint256 cleanState = vm.snapshotState();
        {
            uint256 deployerPrivateKey = 0xA11CE123;
            address governance = address(0xB0B);
            address rotatedServiceOperator = address(0x515E);
            address rotatedParentOwner = address(0xE115);
            bytes32 parentNode = keccak256("walletmera.eth");
            bytes32 migratedParentNode = keccak256("walletmera-next.eth");
            SingletonCreate2FactoryMock singletonFactory = new SingletonCreate2FactoryMock();
            vm.etch(MERAWalletConstants.DETERMINISTIC_CREATE2_DEPLOYER, address(singletonFactory).code);
            vm.setEnv("PRIVATE_KEY", vm.toString(deployerPrivateKey));
            vm.setEnv("WALLET_MERA_LOGIN_AUTHORIZER_ADDRESS", vm.toString(authorizer));
            vm.setEnv("WALLET_MERA_GOVERNANCE_ADDRESS", vm.toString(governance));
            vm.setEnv("WALLET_MERA_SERVICE_OPERATOR_ADDRESS", vm.toString(address(0)));
            vm.setEnv("WALLET_MERA_INITIAL_ENS_PARENT_NODE", vm.toString(parentNode));
            vm.setEnv("WALLET_MERA_ENS_PARENT_NODE", vm.toString(parentNode));

            DeployMERAWalletStack script = new DeployMERAWalletStack();
            (, MERAWalletLoginRegistry registry,,, MERAWalletENSResolver deterministicResolver) = script.run();
            assertEq(registry.owner(), governance);
            assertEq(registry.owner(parentNode), governance);

            MERAWalletENSResolver replacement = new MERAWalletENSResolver(address(registry));
            vm.startPrank(governance);
            registry.setServiceOperator(rotatedServiceOperator);
            registry.setDefaultResolver(address(replacement));
            registry.setOwner(parentNode, rotatedParentOwner);
            registry.proposeParentNode(migratedParentNode);
            vm.stopPrank();
            skip(registry.PARENT_NODE_CHANGE_DELAY());
            vm.prank(governance);
            registry.executeParentNodeChange();
            vm.setEnv("WALLET_MERA_ENS_PARENT_NODE", vm.toString(migratedParentNode));

            (, MERAWalletLoginRegistry rerunRegistry,,, MERAWalletENSResolver rerunDeterministicResolver) = script.run();
            assertEq(address(rerunRegistry), address(registry));
            assertEq(address(rerunDeterministicResolver), address(deterministicResolver));
            assertEq(registry.serviceOperator(), rotatedServiceOperator);
            assertEq(registry.defaultResolver(), address(replacement));
            assertEq(registry.owner(parentNode), rotatedParentOwner);
            assertEq(registry.parentNode(), migratedParentNode);
            assertEq(registry.parentNodeActivationEpoch(parentNode), 1);
        }

        assertTrue(vm.revertToState(cleanState));
        {
            uint256 satelliteDeployerPrivateKey = 0xA11CE124;
            address deploymentOwner = vm.addr(satelliteDeployerPrivateKey);
            address governance = address(0xB0B);
            bytes32 initialParentNode = keccak256("walletmera.eth");
            SingletonCreate2FactoryMock satelliteSingletonFactory = new SingletonCreate2FactoryMock();
            vm.etch(MERAWalletConstants.DETERMINISTIC_CREATE2_DEPLOYER, address(satelliteSingletonFactory).code);
            vm.setEnv("PRIVATE_KEY", vm.toString(satelliteDeployerPrivateKey));
            vm.setEnv("WALLET_MERA_LOGIN_AUTHORIZER_ADDRESS", vm.toString(authorizer));
            vm.setEnv("WALLET_MERA_GOVERNANCE_ADDRESS", vm.toString(governance));
            vm.setEnv("WALLET_MERA_SERVICE_OPERATOR_ADDRESS", vm.toString(address(0)));
            vm.setEnv("WALLET_MERA_INITIAL_ENS_PARENT_NODE", vm.toString(initialParentNode));
            vm.chainId(137);

            DeployMERAWalletStack satelliteScript = new DeployMERAWalletStack();
            (, MERAWalletLoginRegistry satelliteRegistry,,,) = satelliteScript.run();

            assertEq(
                uint256(satelliteRegistry.REGISTRY_MODE()), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite)
            );
            assertEq(satelliteRegistry.owner(), governance);
            assertEq(satelliteRegistry.owner(initialParentNode), deploymentOwner);
            (, MERAWalletLoginRegistry rerunSatelliteRegistry,,,) = satelliteScript.run();
            assertEq(address(rerunSatelliteRegistry), address(satelliteRegistry));
            assertEq(rerunSatelliteRegistry.owner(), governance);
        }
    }

    function _withDifferentMetadata(bytes memory creationCode) private pure returns (bytes memory) {
        uint256 codeLength = creationCode.length;
        uint256 metadataLength =
            (uint256(uint8(creationCode[codeLength - 2])) << 8) | uint256(uint8(creationCode[codeLength - 1]));
        require(metadataLength > 10 && metadataLength + 2 <= codeLength);
        uint256 metadataByte = codeLength - metadataLength - 2 + 10;
        creationCode[metadataByte] = bytes1(uint8(creationCode[metadataByte]) ^ 1);
        return creationCode;
    }

    function _deployStack(MERAWalletLoginRegistryTypes.RegistryMode mode, bytes32 walletNamespace)
        private
        returns (StackAddresses memory stack)
    {
        stack.implementation = deployer.deploy(
            MERACrossChainDeploymentConstants.WALLET_IMPLEMENTATION_SALT,
            abi.encodePacked(
                type(BaseMERAWallet).creationCode,
                abi.encode(address(1), address(2), address(3), address(0), address(0))
            )
        );
        stack.registry = deployer.deploy(
            MERACrossChainDeploymentConstants.LOGIN_REGISTRY_SALT,
            abi.encodePacked(
                type(MERAWalletLoginRegistry).creationCode,
                abi.encode(address(this), mode, keccak256("walletmera.eth"), address(0))
            )
        );
        stack.ensResolver = deployer.deploy(
            MERACrossChainDeploymentConstants.ENS_RESOLVER_SALT,
            abi.encodePacked(type(MERAWalletENSResolver).creationCode, abi.encode(stack.registry))
        );
        stack.verifier = deployer.deploy(
            MERACrossChainDeploymentConstants.LOGIN_VERIFIER_SALT,
            abi.encodePacked(type(MERALoginSignatureVerifier).creationCode, abi.encode(authorizer))
        );
        stack.factory = deployer.deploy(
            MERACrossChainDeploymentConstants.WALLET_FACTORY_SALT,
            abi.encodePacked(
                type(MERAWalletMetaProxyCloneFactory).creationCode,
                abi.encode(stack.implementation, stack.registry, walletNamespace)
            )
        );

        stack.wallet = MERAWalletMetaProxyCloneFactory(stack.factory).predictWallet(keccak256(bytes("alice")));
    }
}
