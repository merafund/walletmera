// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {MERAWalletENSResolver} from "../src/MERAWalletENSResolver.sol";
import {MERAWalletLoginRegistry} from "../src/MERAWalletLoginRegistry.sol";
import {IMERAWalletLoginRegistryErrors} from "../src/interfaces/IMERAWalletLoginRegistryErrors.sol";
import {IMERAENSResolverHooks} from "../src/interfaces/ens/IMERAENSResolverHooks.sol";
import {MERAWalletLoginRegistryTypes} from "../src/types/MERAWalletLoginRegistryTypes.sol";

contract ENSWalletRolesMock {
    address public immutable guardian;
    address public immutable emergency;

    constructor(address guardian_, address emergency_) {
        guardian = guardian_;
        emergency = emergency_;
    }
}

contract ClassicAddrResolverMock {
    address internal immutable _target;

    constructor(address target_) {
        _target = target_;
    }

    function addr(bytes32) external view returns (address) {
        return _target;
    }

    function supportsInterface(bytes4) external pure returns (bool) {
        return false;
    }

    function text(bytes32, string calldata) external pure returns (string memory) {
        return "classic-text";
    }
}

contract ExtendedAddrResolverMock {
    address internal immutable _target;

    constructor(address target_) {
        _target = target_;
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == 0x9061b923;
    }

    function resolve(bytes calldata, bytes calldata data) external view returns (bytes memory) {
        if (bytes4(data) == bytes4(keccak256("text(bytes32,string)"))) return abi.encode("extended-text");
        return abi.encode(_target);
    }
}

contract HooklessExtendedResolverMock {
    address public immutable LOGIN_REGISTRY;

    constructor(address registry_) {
        LOGIN_REGISTRY = registry_;
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == 0x9061b923;
    }
}

contract MERAWalletENSTest is Test {
    bytes32 internal parentNode;
    address internal serviceOperator = address(0x515E);
    address internal alice = address(0xA11CE);
    address internal operator = address(0x0B);

    MERAWalletLoginRegistry internal registry;
    MERAWalletENSResolver internal resolver;

    function setUp() public {
        parentNode = _subnode(_subnode(bytes32(0), keccak256("eth")), keccak256("walletmera"));
        registry = new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Canonical, parentNode, serviceOperator
        );
        resolver = new MERAWalletENSResolver(address(registry));
        registry.setDefaultResolver(address(resolver));
        registry.addFactory(address(this));
        vm.deal(address(this), 1_000 ether);
    }

    function testConstructorAndParentRecord() public view {
        assertEq(registry.parentNode(), parentNode);
        assertEq(registry.PARENT_NODE_CHANGE_DELAY(), 24 hours);
        assertEq(registry.parentEpoch(), 1);
        assertEq(
            uint256(registry.parentNodeStatus(parentNode)),
            uint256(MERAWalletLoginRegistryTypes.ParentNodeStatus.Active)
        );
        assertEq(registry.parentNodeActivationEpoch(parentNode), 1);
        assertEq(registry.owner(parentNode), address(this));
        assertEq(registry.defaultResolver(), address(resolver));
        assertEq(registry.serviceOperator(), serviceOperator);
        assertTrue(registry.recordExists(parentNode));
        assertFalse(registry.recordExists(bytes32(uint256(1))));
    }

    function testParentNodeActivationUsesSingleCancelableTimelock() public {
        bytes32 nextParent = _subnode(parentNode, keccak256("new"));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidParentNode.selector);
        registry.proposeParentNode(bytes32(0));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidParentNodeStatus.selector);
        registry.proposeParentNode(parentNode);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        registry.proposeParentNode(nextParent);

        registry.proposeParentNode(nextParent);
        (
            MERAWalletLoginRegistryTypes.ParentNodeChangeKind kind,
            bytes32 pendingNode,
            bool enabled,
            uint64 executeAfter
        ) = registry.pendingParentNodeChange();
        assertEq(uint256(kind), uint256(MERAWalletLoginRegistryTypes.ParentNodeChangeKind.Activate));
        assertEq(pendingNode, nextParent);
        assertTrue(enabled);
        assertEq(executeAfter, block.timestamp + 24 hours);
        bytes32 pendingLoginNode = _subnode(nextParent, keccak256("alice"));
        vm.expectRevert(MERAWalletENSResolver.NameOutsideParent.selector);
        resolver.resolve(_dns2("alice", "new"), abi.encodeWithSignature("addr(bytes32)", pendingLoginNode));

        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeChangeAlreadyPending.selector);
        registry.proposeParentNode(keccak256("another.eth"));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeChangeNotReady.selector);
        registry.executeParentNodeChange();
        registry.cancelParentNodeChange();
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeChangeNotPending.selector);
        registry.executeParentNodeChange();

        registry.proposeParentNode(nextParent);
        skip(24 hours);
        registry.executeParentNodeChange();

        assertEq(registry.parentNode(), nextParent);
        assertEq(registry.parentEpoch(), 2);
        assertEq(registry.parentNodeChangeNonce(), 1);
        assertEq(registry.parentNodeRetirementEpoch(parentNode), 1);
        assertEq(registry.parentNodeActivationEpoch(nextParent), 2);
        assertEq(
            uint256(registry.parentNodeStatus(parentNode)),
            uint256(MERAWalletLoginRegistryTypes.ParentNodeStatus.Legacy)
        );
        assertEq(
            uint256(registry.parentNodeStatus(nextParent)),
            uint256(MERAWalletLoginRegistryTypes.ParentNodeStatus.Active)
        );
        assertEq(registry.owner(nextParent), address(this));
        assertEq(registry.resolver(nextParent), address(resolver));

        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeDirectWritesDisabled.selector);
        registry.setSubnodeOwner(parentNode, keccak256("late"), alice);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeAlreadyUsed.selector);
        registry.proposeParentNode(parentNode);
    }

    function testParentActivationRejectsPreviouslyAllocatedNamespaceAndTimelockRace() public {
        bytes32 usedParent = registry.setSubnodeOwner(parentNode, keccak256("used"), alice);
        vm.prank(alice);
        registry.setSubnodeOwner(usedParent, keccak256("alice"), alice);
        vm.prank(alice);
        registry.setOwner(usedParent, address(0));

        assertTrue(registry.nodeEverAllocated(usedParent));
        assertTrue(registry.nodeHasSubnodeHistory(usedParent));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeAlreadyUsed.selector);
        registry.proposeParentNode(usedParent);

        bytes32 racedParent = _subnode(parentNode, keccak256("raced"));
        registry.proposeParentNode(racedParent);
        registry.setSubnodeOwner(parentNode, keccak256("raced"), alice);
        vm.prank(alice);
        registry.setOwner(racedParent, address(0));
        skip(registry.PARENT_NODE_CHANGE_DELAY());
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeAlreadyUsed.selector);
        registry.executeParentNodeChange();
    }

    function testLegacyParentCanBeDisabledAndRestoredWithoutDeletingRecords() public {
        _register("alice", alice);
        bytes32 aliceNode = registry.nodeOf("alice");
        bytes32 child;
        vm.prank(alice);
        child = registry.setSubnodeOwner(aliceNode, keccak256("app"), alice);
        bytes32 nextParent = _subnode(parentNode, keccak256("new"));
        _activateParent(nextParent);

        registry.proposeLegacyParentNodeStatus(parentNode, false);
        skip(24 hours);
        registry.executeParentNodeChange();
        assertFalse(registry.isSupportedParentNode(parentNode));
        assertEq(registry.owner(aliceNode), alice);
        assertEq(registry.owner(child), alice);
        vm.expectRevert(MERAWalletENSResolver.NameOutsideParent.selector);
        resolver.resolve(_dns1("alice"), abi.encodeWithSignature("addr(bytes32)", aliceNode));

        registry.proposeLegacyParentNodeStatus(parentNode, true);
        skip(24 hours);
        registry.executeParentNodeChange();
        assertTrue(registry.isSupportedParentNode(parentNode));
        bytes memory resolved = resolver.resolve(_dns1("alice"), abi.encodeWithSignature("addr(bytes32)", aliceNode));
        assertEq(abi.decode(resolved, (address)), alice);
        assertEq(registry.owner(child), alice);
    }

    function testRepeatedParentMigrationsResolveEligibleLoginsAndSyncAliases() public {
        _register("alice", alice);
        bytes32 parentB = _subnode(parentNode, keccak256("new"));
        _activateParent(parentB);

        bytes32 aliceB = registry.nodeOfAtParent(parentB, "alice");
        assertEq(registry.owner(aliceB), address(0));
        bytes memory resolved =
            resolver.resolve(_dns2("alice", "new"), abi.encodeWithSignature("addr(bytes32)", aliceB));
        assertEq(abi.decode(resolved, (address)), alice);
        bytes memory multicoin =
            resolver.resolve(_dns2("alice", "new"), abi.encodeWithSignature("addr(bytes32,uint256)", aliceB, 60));
        assertEq(abi.decode(multicoin, (bytes)), abi.encodePacked(alice));
        assertEq(registry.syncLoginNode(parentB, "alice"), aliceB);
        assertEq(registry.syncLoginNode(parentB, "alice"), aliceB);
        assertEq(registry.owner(aliceB), alice);
        assertEq(resolver.addr(aliceB), alice);

        _register("bobby", operator);
        bytes32 bobbyA = registry.nodeOfAtParent(parentNode, "bobby");
        bytes32 bobbyB = registry.nodeOfAtParent(parentB, "bobby");
        assertFalse(registry.isLoginEligibleAtParent(parentNode, keccak256("bobby")));
        assertTrue(registry.isLoginEligibleAtParent(parentB, keccak256("bobby")));
        resolved = resolver.resolve(_dns1("bobby"), abi.encodeWithSignature("addr(bytes32)", bobbyA));
        assertEq(abi.decode(resolved, (address)), address(0));
        resolved = resolver.resolve(_dns2("bobby", "new"), abi.encodeWithSignature("addr(bytes32)", bobbyB));
        assertEq(abi.decode(resolved, (address)), operator);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeLoginNotEligible.selector);
        registry.syncLoginNode(parentNode, "bobby");

        bytes32 parentC = _subnode(parentB, keccak256("v2"));
        _activateParent(parentC);
        string[] memory logins = new string[](2);
        logins[0] = "alice";
        logins[1] = "bobby";
        bytes32[] memory synced = registry.syncLoginNodes(parentC, logins);
        assertEq(synced[0], registry.nodeOfAtParent(parentC, "alice"));
        assertEq(synced[1], registry.nodeOfAtParent(parentC, "bobby"));

        _register("charlie", address(0xC0FFEE));
        assertFalse(registry.isLoginEligibleAtParent(parentNode, keccak256("charlie")));
        assertFalse(registry.isLoginEligibleAtParent(parentB, keccak256("charlie")));
        assertTrue(registry.isLoginEligibleAtParent(parentC, keccak256("charlie")));

        registry.proposeLegacyParentNodeStatus(parentB, false);
        skip(24 hours);
        registry.executeParentNodeChange();
        vm.expectRevert(MERAWalletENSResolver.NameOutsideParent.selector);
        resolver.resolve(_dns2("alice", "new"), abi.encodeWithSignature("addr(bytes32)", aliceB));
        resolved = resolver.resolve(_dns3("alice", "v2", "new"), abi.encodeWithSignature("addr(bytes32)", synced[0]));
        assertEq(abi.decode(resolved, (address)), alice);
    }

    function testActiveParentDirectWritesCannotOccupyVirtualLoginAlias() public {
        _register("alice", alice);
        bytes32 nextParent = _subnode(parentNode, keccak256("new"));
        _activateParent(nextParent);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedLoginNode.selector);
        registry.setSubnodeOwner(nextParent, keccak256("alice"), operator);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedLoginNode.selector);
        registry.registerServiceDomain(keccak256("alice"), operator, address(0), 0);
    }

    function testConstructorRejectsZeroParentAndResolverRejectsInvalidRegistry() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidParentNode.selector);
        new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Canonical, bytes32(0), address(0)
        );

        vm.expectRevert(MERAWalletENSResolver.InvalidRegistry.selector);
        new MERAWalletENSResolver(address(0x1234));
    }

    function testOwnerCanUpdateResolverAndServiceOperator() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.setDefaultResolver(address(0));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.setDefaultResolver(address(0x1234));

        MERAWalletLoginRegistry foreignRegistry = new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Canonical, keccak256("foreign.eth"), address(0)
        );
        MERAWalletENSResolver foreignResolver = new MERAWalletENSResolver(address(foreignRegistry));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.setDefaultResolver(address(foreignResolver));

        HooklessExtendedResolverMock hookless = new HooklessExtendedResolverMock(address(registry));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.setDefaultResolver(address(hookless));

        registry.setServiceOperator(address(0));
        assertEq(registry.serviceOperator(), address(0));
    }

    function testRegistrationCreatesProtectedENSNodeAndDynamicAddress() public {
        bytes32 expectedNode = _subnode(parentNode, keccak256("alice"));
        vm.recordLogs();
        _register("alice", alice);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool sawAddrChanged;
        bool sawAddressChanged;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter != address(resolver) || logs[i].topics.length < 2 || logs[i].topics[1] != expectedNode)
            {
                continue;
            }
            if (logs[i].topics[0] == keccak256("AddrChanged(bytes32,address)")) sawAddrChanged = true;
            if (logs[i].topics[0] == keccak256("AddressChanged(bytes32,uint256,bytes)")) sawAddressChanged = true;
        }
        assertTrue(sawAddrChanged);
        assertTrue(sawAddressChanged);
        bytes32 aliceNode = registry.nodeOf("alice");

        assertEq(aliceNode, _subnode(parentNode, keccak256("alice")));
        assertEq(registry.owner(aliceNode), alice);
        assertEq(registry.resolver(aliceNode), address(resolver));
        assertEq(registry.ttl(aliceNode), 0);
        assertTrue(registry.recordExists(aliceNode));
        assertTrue(registry.isLoginNode(aliceNode));
        assertEq(resolver.addr(aliceNode), alice);
        assertEq(resolver.addr(aliceNode, 60), abi.encodePacked(alice));
        assertEq(resolver.addr(aliceNode, 0), "");

        vm.startPrank(alice);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedLoginNode.selector);
        registry.setOwner(aliceNode, address(0xB0B));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedLoginNode.selector);
        registry.setResolver(aliceNode, address(0xB0B));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedLoginNode.selector);
        registry.setRecord(aliceNode, alice, address(resolver), 1);
        vm.expectRevert(MERAWalletENSResolver.ProtectedLoginNode.selector);
        resolver.setAddr(aliceNode, address(0xB0B));
        registry.setTTL(aliceNode, 300);
        vm.stopPrank();
        assertEq(registry.ttl(aliceNode), 300);
    }

    function testLoginRegistrationCannotOverwriteExistingServiceNode() public {
        registry.registerServiceDomain(keccak256("alice"), address(this), address(0xCAFE), 0);
        MERAWalletLoginRegistryTypes.RegistrationParams memory registration;
        registration.login = "alice";
        registration.walletId = keccak256("alice");
        registration.wallet = alice;
        vm.expectRevert(IMERAWalletLoginRegistryErrors.NodeAlreadyExists.selector);
        registry.registerLogin(registration);
    }

    function testOwnerAndApprovedOperatorCreateNestedSubdomainsAndAddressRecords() public {
        _register("alice", alice);
        bytes32 aliceNode = registry.nodeOf("alice");
        bytes32 appLabel = keccak256("app");
        bytes32 appNode = _subnode(aliceNode, appLabel);

        vm.prank(alice);
        assertEq(registry.setSubnodeOwner(aliceNode, appLabel, alice), appNode);
        vm.prank(alice);
        registry.setApprovalForAll(operator, true);
        assertTrue(registry.isApprovedForAll(alice, operator));

        vm.startPrank(operator);
        registry.setResolver(appNode, address(resolver));
        registry.setTTL(appNode, 120);
        resolver.setAddr(appNode, address(0xBEEF));
        bytes32 apiNode = registry.setSubnodeOwner(appNode, keccak256("api"), operator);
        registry.setSubnodeRecord(appNode, keccak256("v2"), operator, address(resolver), 15);
        vm.stopPrank();

        assertEq(registry.owner(appNode), alice);
        assertEq(registry.resolver(appNode), address(resolver));
        assertEq(registry.ttl(appNode), 120);
        assertEq(resolver.addr(appNode), address(0xBEEF));
        assertEq(registry.owner(apiNode), operator);

        vm.prank(alice);
        registry.setApprovalForAll(operator, false);
        vm.prank(operator);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.UnauthorizedNodeOperation.selector);
        registry.setTTL(appNode, 1);
    }

    function testSetRecordAndParentOwnershipFollowENSInterface() public {
        bytes32 label = keccak256("docs");
        registry.setSubnodeRecord(parentNode, label, alice, address(resolver), 60);
        bytes32 node = _subnode(parentNode, label);

        vm.prank(alice);
        registry.setRecord(node, operator, address(0x1234), 90);
        assertEq(registry.owner(node), operator);
        assertEq(registry.resolver(node), address(0x1234));
        assertEq(registry.ttl(node), 90);

        registry.setOwner(parentNode, alice);
        assertEq(registry.owner(), address(this));
        assertEq(registry.owner(parentNode), alice);

        vm.prank(alice);
        registry.setApprovalForAll(operator, true);
        vm.prank(operator);
        registry.setOwner(parentNode, operator);
        assertEq(registry.owner(parentNode), operator);
        assertEq(registry.owner(), address(this));

        registry.transferOwnership(alice);
        assertEq(registry.owner(), alice);
        assertEq(registry.owner(parentNode), operator);
    }

    function testParentResolverWritesRevertInsteadOfEmittingNoOp() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedParentNode.selector);
        registry.setResolver(parentNode, address(0x1234));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedParentNode.selector);
        registry.setRecord(parentNode, alice, address(0x1234), 90);
    }

    function testServiceOperatorCreatesOnlyUnusedDirectNodesAndOwnerCanRevokeIt() public {
        bytes32 label = keccak256("registry");
        vm.prank(serviceOperator);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ServiceLabelNotAllowed.selector);
        registry.registerServiceDomain(label, alice, address(0), 0);
        registry.setServiceLabelAllowed(label, true);
        vm.prank(serviceOperator);
        bytes32 node = registry.registerServiceDomain(label, alice, address(0xCAFE), 42);
        assertEq(node, _subnode(parentNode, label));
        assertEq(registry.owner(node), alice);
        assertEq(registry.resolver(node), address(resolver));
        assertEq(registry.ttl(node), 42);
        assertEq(resolver.addr(node), address(0xCAFE));

        vm.prank(serviceOperator);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ServiceLabelNotAllowed.selector);
        registry.registerServiceDomain(label, alice, address(0), 0);

        registry.setServiceOperator(address(0));
        vm.prank(serviceOperator);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.UnauthorizedServiceOperator.selector);
        registry.registerServiceDomain(keccak256("rating"), alice, address(0), 0);
    }

    function testServiceTargetRequiresDefaultResolver() public {
        MERAWalletLoginRegistry unconfigured = new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Canonical, parentNode, address(0)
        );
        vm.expectRevert(IMERAWalletLoginRegistryErrors.DefaultResolverNotSet.selector);
        unconfigured.registerServiceDomain(keccak256("registry"), alice, address(0), 0);
    }

    function testReleasedServiceNodeReclaimClearsOldTarget() public {
        bytes32 label = keccak256("registry");
        bytes32 node = registry.registerServiceDomain(label, address(this), address(0xCAFE), 0);
        resolver.setAddr(node, 501, bytes("stale-solana"));
        uint256 previousGeneration = resolver.addressRecordGeneration(node);
        registry.setOwner(node, address(0));
        registry.registerServiceDomain(label, address(this), address(0), 0);
        assertEq(resolver.addr(node), address(0));
        assertEq(resolver.addr(node, 501), "");
        assertEq(resolver.addressRecordGeneration(node), previousGeneration + 1);
    }

    function testReleasedServiceCannotLeakMulticoinIntoLogin() public {
        bytes32 label = keccak256("alice");
        bytes32 node = registry.registerServiceDomain(label, address(this), address(0xCAFE), 0);
        resolver.setAddr(node, 501, bytes("stale-solana"));
        registry.setOwner(node, address(0));

        _register("alice", alice);

        assertEq(registry.owner(node), alice);
        assertEq(resolver.addr(node), alice);
        assertEq(resolver.addr(node, 501), "");
    }

    function testReleasedServiceWithChildrenCannotBeReclaimedOrBecomeLogin() public {
        bytes32 label = keccak256("bobby");
        bytes32 node = registry.registerServiceDomain(label, address(this), address(0xCAFE), 0);
        registry.setSubnodeOwner(node, keccak256("app"), alice);
        registry.setOwner(node, address(0));

        vm.expectRevert(IMERAWalletLoginRegistryErrors.NodeHasSubnodeHistory.selector);
        registry.registerServiceDomain(label, address(this), address(0), 0);

        bytes32 secret = keccak256(abi.encode("bobby", alice));
        bytes32 commitment = registry.makeCommitment(
            "bobby", keccak256("bobby"), alice, address(this), bytes32(0), secret, 0, keccak256(""), ""
        );
        registry.commit(commitment);
        skip(60 seconds);
        MERAWalletLoginRegistryTypes.RegistrationParams memory registration;
        registration.login = "bobby";
        registration.walletId = keccak256("bobby");
        registration.wallet = alice;
        registration.secret = secret;
        uint256 price = registry.priceOf("bobby");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.NodeHasSubnodeHistory.selector);
        registry.registerLogin{value: price}(registration);
    }

    function testLoginMigrationMovesNodeOwnersAndKeepsChildren() public {
        ENSWalletRolesMock aliceWallet = new ENSWalletRolesMock(address(0xAA), address(0xEE));
        ENSWalletRolesMock bobWallet = new ENSWalletRolesMock(address(0xAA), address(0xEE));
        _register("alice", address(aliceWallet));
        _register("bobby", address(bobWallet));
        bytes32 aliceNode = registry.nodeOf("alice");
        bytes32 bobNode = registry.nodeOf("bobby");

        vm.prank(address(aliceWallet));
        bytes32 child = registry.setSubnodeOwner(aliceNode, keccak256("app"), address(0xA99));
        vm.prank(address(aliceWallet));
        registry.requestLoginMigration("alice", "bobby", address(bobWallet));
        vm.prank(address(bobWallet));
        registry.confirmLoginMigration("alice");

        assertEq(registry.owner(aliceNode), address(bobWallet));
        assertEq(registry.owner(bobNode), address(aliceWallet));
        assertEq(resolver.addr(aliceNode), address(bobWallet));
        assertEq(resolver.addr(bobNode), address(aliceWallet));
        assertEq(registry.owner(child), address(0xA99));
    }

    function testLoginMigrationUpdatesActiveAndLegacyAliasesWithoutDeletingChildren() public {
        ENSWalletRolesMock aliceWallet = new ENSWalletRolesMock(address(0xAA), address(0xEE));
        ENSWalletRolesMock bobWallet = new ENSWalletRolesMock(address(0xAA), address(0xEE));
        _register("alice", address(aliceWallet));
        _register("bobby", address(bobWallet));
        bytes32 aliceA = registry.nodeOf("alice");
        bytes32 bobA = registry.nodeOf("bobby");

        bytes32 parentB = _subnode(parentNode, keccak256("new"));
        _activateParent(parentB);
        bytes32 aliceB = registry.syncLoginNode(parentB, "alice");
        bytes32 bobB = registry.syncLoginNode(parentB, "bobby");
        vm.prank(address(aliceWallet));
        bytes32 child = registry.setSubnodeOwner(aliceB, keccak256("app"), address(0xA99));

        vm.prank(address(aliceWallet));
        registry.requestLoginMigration("alice", "bobby", address(bobWallet));
        vm.prank(address(bobWallet));
        registry.confirmLoginMigration("alice");

        assertEq(registry.owner(aliceA), address(bobWallet));
        assertEq(registry.owner(aliceB), address(bobWallet));
        assertEq(registry.owner(bobA), address(aliceWallet));
        assertEq(registry.owner(bobB), address(aliceWallet));
        assertEq(resolver.addr(aliceA), address(bobWallet));
        assertEq(resolver.addr(aliceB), address(bobWallet));
        assertEq(registry.owner(child), address(0xA99));
    }

    function testDefaultResolverRotationRepairsExistingLoginNodes() public {
        _register("alice", alice);
        bytes32 aliceNode = registry.nodeOf("alice");
        MERAWalletENSResolver replacement = new MERAWalletENSResolver(address(registry));

        registry.setDefaultResolver(address(replacement));

        assertEq(registry.resolver(parentNode), address(replacement));
        assertEq(registry.resolver(aliceNode), address(replacement));
        assertEq(replacement.addr(aliceNode), alice);
        vm.prank(alice);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ProtectedLoginNode.selector);
        registry.setResolver(aliceNode, address(resolver));
    }

    function testWildcardResolveLegacyAndMulticoinForNestedNode() public {
        _register("alice", alice);
        bytes32 aliceNode = registry.nodeOf("alice");
        bytes32 appNode;
        vm.startPrank(alice);
        appNode = registry.setSubnodeOwner(aliceNode, keccak256("app"), alice);
        resolver.setAddr(appNode, address(0xBEEF));
        resolver.setAddr(appNode, 501, bytes("sol-address"));
        vm.stopPrank();

        bytes memory name = _dns2("app", "alice");
        bytes memory legacy = resolver.resolve(name, abi.encodeWithSignature("addr(bytes32)", appNode));
        assertEq(abi.decode(legacy, (address)), address(0xBEEF));

        bytes memory multicoin = resolver.resolve(name, abi.encodeWithSignature("addr(bytes32,uint256)", appNode, 60));
        assertEq(abi.decode(multicoin, (bytes)), abi.encodePacked(address(0xBEEF)));
        bytes memory unsupported =
            resolver.resolve(name, abi.encodeWithSignature("addr(bytes32,uint256)", appNode, 501));
        assertEq(abi.decode(unsupported, (bytes)), "sol-address");
    }

    function testWildcardRoutesClassicAndExtendedCustomResolvers() public {
        bytes32 classicNode = registry.setSubnodeOwner(parentNode, keccak256("classic"), address(this));
        ClassicAddrResolverMock classic = new ClassicAddrResolverMock(address(0xCAFE));
        registry.setResolver(classicNode, address(classic));
        bytes memory classicResult =
            resolver.resolve(_dns1("classic"), abi.encodeWithSignature("addr(bytes32)", classicNode));
        assertEq(abi.decode(classicResult, (address)), address(0xCAFE));
        vm.expectRevert(MERAWalletENSResolver.InvalidResolveData.selector);
        resolver.resolve(_dns1("classic"), abi.encodeWithSignature("addr(bytes32)", bytes32(uint256(1))));
        bytes memory classicText =
            resolver.resolve(_dns1("classic"), abi.encodeWithSignature("text(bytes32,string)", classicNode, "url"));
        assertEq(abi.decode(classicText, (string)), "classic-text");

        bytes32 extendedNode = registry.setSubnodeOwner(parentNode, keccak256("extended"), address(this));
        ExtendedAddrResolverMock extended = new ExtendedAddrResolverMock(address(0xBEEF));
        registry.setResolver(extendedNode, address(extended));
        bytes memory extendedResult =
            resolver.resolve(_dns1("extended"), abi.encodeWithSignature("addr(bytes32)", extendedNode));
        assertEq(abi.decode(extendedResult, (address)), address(0xBEEF));
        bytes memory extendedText =
            resolver.resolve(_dns1("extended"), abi.encodeWithSignature("text(bytes32,string)", extendedNode, "url"));
        assertEq(abi.decode(extendedText, (string)), "extended-text");

        bytes32 childNode = _subnode(extendedNode, keccak256("child"));
        bytes memory inherited =
            resolver.resolve(_dns2("child", "extended"), abi.encodeWithSignature("addr(bytes32)", childNode));
        assertEq(abi.decode(inherited, (address)), address(0xBEEF));

        bytes32 classicChild = _subnode(classicNode, keccak256("child"));
        vm.expectRevert(MERAWalletENSResolver.UnsupportedResolverProfile.selector);
        resolver.resolve(_dns2("child", "classic"), abi.encodeWithSignature("addr(bytes32)", classicChild));
    }

    function testResolveRejectsMalformedForeignMismatchedAndUnsupportedQueries() public {
        bytes32 node = registry.setSubnodeOwner(parentNode, keccak256("app"), address(this));

        vm.expectRevert(MERAWalletENSResolver.InvalidDNSName.selector);
        resolver.resolve(hex"03617070", abi.encodeWithSignature("addr(bytes32)", node));
        vm.expectRevert(MERAWalletENSResolver.InvalidDNSName.selector);
        resolver.resolve(hex"0061", abi.encodeWithSignature("addr(bytes32)", node));
        vm.expectRevert(MERAWalletENSResolver.NameOutsideParent.selector);
        resolver.resolve(_foreignDNS(), abi.encodeWithSignature("addr(bytes32)", node));
        vm.expectRevert(MERAWalletENSResolver.InvalidResolveData.selector);
        resolver.resolve(_dns1("app"), abi.encodeWithSignature("addr(bytes32)", bytes32(uint256(1))));
        vm.expectRevert(MERAWalletENSResolver.UnsupportedResolverProfile.selector);
        resolver.resolve(_dns1("app"), abi.encodeWithSignature("text(bytes32,string)", node, "url"));
    }

    function testResolveEnforcesDNSWireLengthLimits() public {
        bytes memory label = new bytes(63);
        for (uint256 i = 0; i < label.length; ++i) {
            label[i] = "a";
        }
        bytes32 node = _subnode(parentNode, keccak256(label));
        bytes memory name = bytes.concat(
            bytes1(uint8(label.length)), label, bytes1(uint8(10)), "walletmera", bytes1(uint8(3)), "eth", bytes1(0)
        );
        bytes memory result = resolver.resolve(name, abi.encodeWithSignature("addr(bytes32)", node));
        assertEq(abi.decode(result, (address)), address(0));

        bytes memory invalidLabel = bytes.concat(bytes1(uint8(64)), new bytes(64), _dnsParent());
        vm.expectRevert(MERAWalletENSResolver.InvalidDNSName.selector);
        resolver.resolve(invalidLabel, abi.encodeWithSignature("addr(bytes32)", bytes32(0)));

        bytes memory maxName = _longDNSName(46);
        bytes32 longNode = _subnode(parentNode, keccak256(new bytes(46)));
        for (uint256 i = 0; i < 3; ++i) {
            longNode = _subnode(longNode, keccak256(new bytes(63)));
        }
        result = resolver.resolve(maxName, abi.encodeWithSignature("addr(bytes32)", longNode));
        assertEq(abi.decode(result, (address)), address(0));

        vm.expectRevert(MERAWalletENSResolver.InvalidDNSName.selector);
        resolver.resolve(_longDNSName(47), abi.encodeWithSignature("addr(bytes32)", bytes32(0)));
    }

    function testResolverAddressAuthorizationAndMulticoinValidation() public {
        bytes32 node = registry.setSubnodeOwner(parentNode, keccak256("app"), alice);
        vm.prank(operator);
        vm.expectRevert(MERAWalletENSResolver.UnauthorizedAddressUpdate.selector);
        resolver.setAddr(node, address(0xBEEF));

        vm.startPrank(alice);
        resolver.setAddr(node, 501, bytes("sol-address"));
        vm.expectRevert(MERAWalletENSResolver.InvalidAddressBytes.selector);
        resolver.setAddr(node, 60, hex"1234");
        resolver.setAddr(node, 60, abi.encodePacked(address(0xBEEF)));
        vm.stopPrank();
        assertEq(resolver.addr(node), address(0xBEEF));
        assertEq(resolver.addr(node, 501), bytes("sol-address"));
        vm.prank(alice);
        resolver.setAddr(node, 501, "");
        assertEq(resolver.addr(node, 501), "");
    }

    function testSatelliteRejectsENSWritesAndResolverAddressUpdates() public {
        MERAWalletLoginRegistry satellite = new MERAWalletLoginRegistry(
            address(this), MERAWalletLoginRegistryTypes.RegistryMode.Satellite, parentNode, address(0)
        );
        MERAWalletENSResolver satelliteResolver = new MERAWalletENSResolver(address(satellite));

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        satellite.setApprovalForAll(operator, true);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        satellite.registerServiceDomain(keccak256("registry"), address(this), address(0), 0);
        vm.expectRevert(MERAWalletENSResolver.CanonicalRegistryOnly.selector);
        satelliteResolver.setAddr(bytes32(uint256(1)), address(0xBEEF));
    }

    function testSupportsRequiredENSInterfaces() public view {
        assertTrue(resolver.supportsInterface(0x01ffc9a7));
        assertTrue(resolver.supportsInterface(0x3b3b57de));
        assertTrue(resolver.supportsInterface(0xf1cb7e06));
        assertTrue(resolver.supportsInterface(0x9061b923));
        assertTrue(resolver.supportsInterface(type(IMERAENSResolverHooks).interfaceId));
        assertFalse(resolver.supportsInterface(0xffffffff));
    }

    function _register(string memory login, address wallet) private {
        bytes32 loginHash = keccak256(bytes(login));
        bytes32 secret = keccak256(abi.encode(login, wallet));
        bytes32 commitment =
            registry.makeCommitment(login, loginHash, wallet, address(this), bytes32(0), secret, 0, keccak256(""), "");
        registry.commit(commitment);
        skip(60 seconds);

        MERAWalletLoginRegistryTypes.RegistrationParams memory registration;
        registration.login = login;
        registration.walletId = loginHash;
        registration.wallet = wallet;
        registration.secret = secret;
        registry.registerLogin{value: registry.priceOf(login)}(registration);
    }

    function _activateParent(bytes32 nextParent) private {
        registry.proposeParentNode(nextParent);
        skip(registry.PARENT_NODE_CHANGE_DELAY());
        registry.executeParentNodeChange();
    }

    function _subnode(bytes32 node, bytes32 label) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(node, label));
    }

    function _dns1(string memory label) private pure returns (bytes memory) {
        return bytes.concat(
            bytes1(uint8(bytes(label).length)),
            bytes(label),
            bytes1(uint8(10)),
            "walletmera",
            bytes1(uint8(3)),
            "eth",
            bytes1(0)
        );
    }

    function _dns2(string memory first, string memory second) private pure returns (bytes memory) {
        return bytes.concat(
            bytes1(uint8(bytes(first).length)),
            bytes(first),
            bytes1(uint8(bytes(second).length)),
            bytes(second),
            bytes1(uint8(10)),
            "walletmera",
            bytes1(uint8(3)),
            "eth",
            bytes1(0)
        );
    }

    function _dns3(string memory first, string memory second, string memory third) private pure returns (bytes memory) {
        return bytes.concat(
            bytes1(uint8(bytes(first).length)),
            bytes(first),
            bytes1(uint8(bytes(second).length)),
            bytes(second),
            bytes1(uint8(bytes(third).length)),
            bytes(third),
            bytes1(uint8(10)),
            "walletmera",
            bytes1(uint8(3)),
            "eth",
            bytes1(0)
        );
    }

    function _dnsParent() private pure returns (bytes memory) {
        return bytes.concat(bytes1(uint8(10)), "walletmera", bytes1(uint8(3)), "eth", bytes1(0));
    }

    function _longDNSName(uint8 finalLabelLength) private pure returns (bytes memory) {
        bytes memory label63 = new bytes(63);
        return bytes.concat(
            bytes1(uint8(63)),
            label63,
            bytes1(uint8(63)),
            label63,
            bytes1(uint8(63)),
            label63,
            bytes1(finalLabelLength),
            new bytes(finalLabelLength),
            _dnsParent()
        );
    }

    function _foreignDNS() private pure returns (bytes memory) {
        return bytes.concat(bytes1(uint8(3)), "app", bytes1(uint8(7)), "example", bytes1(uint8(3)), "eth", bytes1(0));
    }
}
