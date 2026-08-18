// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Test} from "forge-std/Test.sol";
import {IENSRegistry} from "../src/interfaces/ens/IENSRegistry.sol";
import {SetupMERAENSParent} from "../script/SetupMERAENSParent.s.sol";
import {MERAWalletLoginRegistry} from "../src/MERAWalletLoginRegistry.sol";
import {MERAWalletENSResolver} from "../src/MERAWalletENSResolver.sol";
import {MERAWalletLoginRegistryTypes} from "../src/types/MERAWalletLoginRegistryTypes.sol";

contract HooklessSetupResolverMock {
    MERAWalletLoginRegistry public immutable LOGIN_REGISTRY;

    constructor(MERAWalletLoginRegistry registry_) {
        LOGIN_REGISTRY = registry_;
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == 0x9061b923;
    }
}

contract ENSRegistrySetupMock {
    mapping(bytes32 node => address owner) internal _owners;
    mapping(bytes32 node => address resolver) public resolver;
    mapping(address owner => mapping(address operator => bool approved)) internal _approvals;

    function seedOwner(bytes32 node, address owner_) external {
        _owners[node] = owner_;
    }

    function setApprovalForAll(address owner_, address operator, bool approved) external {
        _approvals[owner_][operator] = approved;
    }

    function owner(bytes32 node) external view returns (address) {
        return _owners[node];
    }

    function isApprovedForAll(address owner_, address operator) external view returns (bool) {
        return _approvals[owner_][operator];
    }

    function setResolver(bytes32 node, address resolver_) external {
        resolver[node] = resolver_;
    }
}

contract ENSNameWrapperSetupMock {
    ENSRegistrySetupMock internal immutable _registry;
    mapping(uint256 tokenId => address owner) internal _owners;
    mapping(address owner => mapping(address operator => bool approved)) internal _approvals;
    mapping(bytes32 node => address resolver) public resolver;

    constructor(ENSRegistrySetupMock registry_) {
        _registry = registry_;
    }

    function seedOwner(bytes32 node, address owner_) external {
        _owners[uint256(node)] = owner_;
    }

    function setApprovalForAll(address owner_, address operator, bool approved) external {
        _approvals[owner_][operator] = approved;
    }

    function ownerOf(uint256 tokenId) external view returns (address) {
        return _owners[tokenId];
    }

    function isApprovedForAll(address owner_, address operator) external view returns (bool) {
        return _approvals[owner_][operator];
    }

    function canModifyName(bytes32 node, address operator) external view returns (bool) {
        address nodeOwner = _owners[uint256(node)];
        return operator == nodeOwner || _approvals[nodeOwner][operator];
    }

    function setResolver(bytes32 node, address resolver_) external {
        resolver[node] = resolver_;
        _registry.setResolver(node, resolver_);
    }
}

contract SetupMERAENSParentHarness is SetupMERAENSParent {
    function runConfigured(
        bool executeChange,
        uint256 deployerPrivateKey,
        IENSRegistry ensRegistry,
        bytes32 parentNode,
        address meraResolver,
        address nameWrapperAddress
    ) external {
        _runConfigured(executeChange, deployerPrivateKey, ensRegistry, parentNode, meraResolver, nameWrapperAddress);
    }

    function configure(
        IENSRegistry ensRegistry,
        bytes32 parentNode,
        address meraResolver,
        address nameWrapperAddress,
        address deployer
    ) external {
        _configure(ensRegistry, parentNode, meraResolver, nameWrapperAddress, deployer);
    }

    function execute(IENSRegistry ensRegistry, bytes32 parentNode, address meraResolver) external {
        _execute(ensRegistry, parentNode, meraResolver, _validateResolver(parentNode, meraResolver));
    }

    function configureAndExecute(
        IENSRegistry ensRegistry,
        bytes32 parentNode,
        address meraResolver,
        address nameWrapperAddress,
        address deployer
    ) external {
        _execute(
            ensRegistry,
            parentNode,
            meraResolver,
            _configure(ensRegistry, parentNode, meraResolver, nameWrapperAddress, deployer)
        );
    }
}

contract SetupMERAENSParentTest is Test {
    bytes32 internal constant PARENT_NODE = keccak256("walletmera.eth");
    address internal constant OWNER = address(0xA11CE);
    address internal constant OPERATOR = address(0x0B);
    SetupMERAENSParentHarness internal setupScript;
    ENSRegistrySetupMock internal ensRegistry;
    ENSNameWrapperSetupMock internal nameWrapper;
    MERAWalletLoginRegistry internal loginRegistry;
    MERAWalletENSResolver internal meraResolver;

    function setUp() public {
        setupScript = new SetupMERAENSParentHarness();
        ensRegistry = new ENSRegistrySetupMock();
        nameWrapper = new ENSNameWrapperSetupMock(ensRegistry);
        loginRegistry = new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Canonical, PARENT_NODE, address(0)
        );
        meraResolver = new MERAWalletENSResolver(address(loginRegistry));
        loginRegistry.setDefaultResolver(address(meraResolver));
    }

    function testConfiguresUnwrappedParentForOwnerAndApprovedOperator() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(0), OWNER);
        assertEq(ensRegistry.resolver(PARENT_NODE), address(meraResolver));

        ensRegistry.setApprovalForAll(OWNER, OPERATOR, true);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(0), OPERATOR
        );
        assertEq(ensRegistry.resolver(PARENT_NODE), address(meraResolver));
    }

    function testConfiguresPendingMigrationParentBeforeTimelockedActivation() public {
        bytes32 nextParent = keccak256("walletmera-next.eth");
        loginRegistry.proposeParentNode(nextParent);
        ensRegistry.seedOwner(nextParent, OWNER);

        setupScript.configure(IENSRegistry(address(ensRegistry)), nextParent, address(meraResolver), address(0), OWNER);

        assertEq(ensRegistry.resolver(nextParent), address(meraResolver));
        assertEq(loginRegistry.parentNode(), PARENT_NODE);
    }

    function testExecutionRechecksExternalResolverAndCanReconfigureBeforeActivation() public {
        bytes32 nextParent = keccak256("walletmera-next.eth");
        loginRegistry.proposeParentNode(nextParent);
        ensRegistry.seedOwner(nextParent, OWNER);
        setupScript.configure(IENSRegistry(address(ensRegistry)), nextParent, address(meraResolver), address(0), OWNER);
        skip(loginRegistry.PARENT_NODE_CHANGE_DELAY());
        ensRegistry.setResolver(nextParent, address(0xBEEF));
        loginRegistry.transferOwnership(address(setupScript));

        vm.expectRevert(SetupMERAENSParent.ResolverSetupFailed.selector);
        setupScript.execute(IENSRegistry(address(ensRegistry)), nextParent, address(meraResolver));

        setupScript.configureAndExecute(
            IENSRegistry(address(ensRegistry)), nextParent, address(meraResolver), address(0), OWNER
        );
        assertEq(ensRegistry.resolver(nextParent), address(meraResolver));
        assertEq(loginRegistry.parentNode(), nextParent);
    }

    function testExecutionRejectsDifferentPendingParent() public {
        bytes32 nextParent = keccak256("walletmera-next.eth");
        loginRegistry.proposeParentNode(nextParent);
        ensRegistry.setResolver(PARENT_NODE, address(meraResolver));

        vm.expectRevert(SetupMERAENSParent.ResolverParentMismatch.selector);
        setupScript.execute(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver));
    }

    function testConfiguredRunConfiguresCurrentParent() public {
        uint256 deployerPrivateKey = 0xA11CE;
        address deployer = vm.addr(deployerPrivateKey);
        ensRegistry.seedOwner(PARENT_NODE, deployer);

        setupScript.runConfigured(
            false,
            deployerPrivateKey,
            IENSRegistry(address(ensRegistry)),
            PARENT_NODE,
            address(meraResolver),
            address(0)
        );

        assertEq(ensRegistry.resolver(PARENT_NODE), address(meraResolver));
    }

    function testConfiguredRunExecutesMaturePendingParent() public {
        uint256 deployerPrivateKey = 0xA11CE;
        address deployer = vm.addr(deployerPrivateKey);
        bytes32 nextParent = keccak256("walletmera-next.eth");
        loginRegistry.proposeParentNode(nextParent);
        loginRegistry.transferOwnership(deployer);
        ensRegistry.seedOwner(nextParent, deployer);
        skip(loginRegistry.PARENT_NODE_CHANGE_DELAY());

        setupScript.runConfigured(
            true, deployerPrivateKey, IENSRegistry(address(ensRegistry)), nextParent, address(meraResolver), address(0)
        );

        assertEq(ensRegistry.resolver(nextParent), address(meraResolver));
        assertEq(loginRegistry.parentNode(), nextParent);
    }

    function testConfigureRejectsRegistryThatDoesNotPersistResolver() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        vm.mockCall(
            address(ensRegistry),
            abi.encodeWithSelector(IENSRegistry.setResolver.selector, PARENT_NODE, address(meraResolver)),
            bytes("")
        );

        vm.expectRevert(SetupMERAENSParent.ResolverSetupFailed.selector);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(0), OWNER);
    }

    function testRejectsParentThatIsNeitherSupportedNorPending() public {
        bytes32 unknownParent = keccak256("unknown.eth");
        ensRegistry.seedOwner(unknownParent, OWNER);
        vm.expectRevert(SetupMERAENSParent.ResolverParentMismatch.selector);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), unknownParent, address(meraResolver), address(0), OWNER
        );
    }

    function testRejectsUnauthorizedOrUnownedUnwrappedParent() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        vm.expectRevert(abi.encodeWithSelector(SetupMERAENSParent.UnauthorizedParentManager.selector, OWNER, OPERATOR));
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(0), OPERATOR
        );

        ensRegistry.seedOwner(PARENT_NODE, address(0));
        vm.expectRevert(SetupMERAENSParent.NameWrapperRequired.selector);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(0), OWNER);
    }

    function testConfiguresWrappedParentForOwnerAndApprovedOperator() public {
        ensRegistry.seedOwner(PARENT_NODE, address(nameWrapper));
        nameWrapper.seedOwner(PARENT_NODE, OWNER);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(nameWrapper), OWNER
        );
        assertEq(nameWrapper.resolver(PARENT_NODE), address(meraResolver));

        nameWrapper.setApprovalForAll(OWNER, OPERATOR, true);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(nameWrapper), OPERATOR
        );
        assertEq(nameWrapper.resolver(PARENT_NODE), address(meraResolver));

        nameWrapper.setApprovalForAll(OWNER, OPERATOR, false);
        vm.expectRevert(abi.encodeWithSelector(SetupMERAENSParent.UnauthorizedParentManager.selector, OWNER, OPERATOR));
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(nameWrapper), OPERATOR
        );
    }

    function testRejectsUnauthorizedWrappedParentManager() public {
        ensRegistry.seedOwner(PARENT_NODE, address(nameWrapper));
        nameWrapper.seedOwner(PARENT_NODE, OWNER);
        vm.expectRevert(abi.encodeWithSelector(SetupMERAENSParent.UnauthorizedParentManager.selector, OWNER, OPERATOR));
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(meraResolver), address(nameWrapper), OPERATOR
        );
    }

    function testRejectsResolverForWrongRegistryOrParent() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        MERAWalletLoginRegistry wrong = new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Canonical, keccak256("wrong.eth"), address(0)
        );
        MERAWalletENSResolver wrongResolver = new MERAWalletENSResolver(address(wrong));
        wrong.setDefaultResolver(address(wrongResolver));
        vm.expectRevert(SetupMERAENSParent.ResolverParentMismatch.selector);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(wrongResolver), address(0), OWNER
        );

        vm.expectRevert(SetupMERAENSParent.InvalidAddress.selector);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(0xBEEF), address(0), OWNER);
    }

    function testRejectsSatelliteOrNonDefaultResolver() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        MERAWalletLoginRegistry satellite = new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Satellite, PARENT_NODE, address(0)
        );
        MERAWalletENSResolver satelliteResolver = new MERAWalletENSResolver(address(satellite));
        satellite.setDefaultResolver(address(satelliteResolver));
        vm.expectRevert(SetupMERAENSParent.ResolverNotCanonical.selector);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(satelliteResolver), address(0), OWNER
        );

        MERAWalletENSResolver replacement = new MERAWalletENSResolver(address(loginRegistry));
        vm.expectRevert(SetupMERAENSParent.ResolverNotDefault.selector);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(replacement), address(0), OWNER);
    }

    function testRejectsENSIP10ResolverWithoutRegistryHooks() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        HooklessSetupResolverMock hookless = new HooklessSetupResolverMock(loginRegistry);
        vm.expectRevert(SetupMERAENSParent.ResolverMissingHooks.selector);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(hookless), address(0), OWNER);
    }
}
