// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Test} from "forge-std/Test.sol";
import {IENSRegistry} from "../src/interfaces/ens/IENSRegistry.sol";
import {SetupMERAENSParent} from "../script/SetupMERAENSParent.s.sol";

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
    mapping(uint256 tokenId => address owner) internal _owners;
    mapping(address owner => mapping(address operator => bool approved)) internal _approvals;
    mapping(bytes32 node => address approved) internal _nodeApprovals;
    mapping(bytes32 node => address resolver) public resolver;

    function seedOwner(bytes32 node, address owner_) external {
        _owners[uint256(node)] = owner_;
    }

    function setApprovalForAll(address owner_, address operator, bool approved) external {
        _approvals[owner_][operator] = approved;
    }

    function approve(bytes32 node, address operator) external {
        _nodeApprovals[node] = operator;
    }

    function ownerOf(uint256 tokenId) external view returns (address) {
        return _owners[tokenId];
    }

    function isApprovedForAll(address owner_, address operator) external view returns (bool) {
        return _approvals[owner_][operator];
    }

    function canModifyName(bytes32 node, address operator) external view returns (bool) {
        address nodeOwner = _owners[uint256(node)];
        return operator == nodeOwner || _approvals[nodeOwner][operator] || _nodeApprovals[node] == operator;
    }

    function setResolver(bytes32 node, address resolver_) external {
        resolver[node] = resolver_;
    }
}

contract SetupMERAENSParentHarness is SetupMERAENSParent {
    function configure(
        IENSRegistry ensRegistry,
        bytes32 parentNode,
        address meraResolver,
        address nameWrapperAddress,
        address deployer
    ) external {
        _configure(ensRegistry, parentNode, meraResolver, nameWrapperAddress, deployer);
    }
}

contract SetupMERAENSParentTest is Test {
    bytes32 internal constant PARENT_NODE = keccak256("walletmera.eth");
    address internal constant OWNER = address(0xA11CE);
    address internal constant OPERATOR = address(0x0B);
    address internal constant RESOLVER = address(0xBEEF);

    SetupMERAENSParentHarness internal setupScript;
    ENSRegistrySetupMock internal ensRegistry;
    ENSNameWrapperSetupMock internal nameWrapper;

    function setUp() public {
        setupScript = new SetupMERAENSParentHarness();
        ensRegistry = new ENSRegistrySetupMock();
        nameWrapper = new ENSNameWrapperSetupMock();
    }

    function testConfiguresUnwrappedParentForOwnerAndApprovedOperator() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, RESOLVER, address(0), OWNER);
        assertEq(ensRegistry.resolver(PARENT_NODE), RESOLVER);

        ensRegistry.setApprovalForAll(OWNER, OPERATOR, true);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, address(0xCAFE), address(0), OPERATOR);
        assertEq(ensRegistry.resolver(PARENT_NODE), address(0xCAFE));
    }

    function testRejectsUnauthorizedOrUnownedUnwrappedParent() public {
        ensRegistry.seedOwner(PARENT_NODE, OWNER);
        vm.expectRevert(abi.encodeWithSelector(SetupMERAENSParent.UnauthorizedParentManager.selector, OWNER, OPERATOR));
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, RESOLVER, address(0), OPERATOR);

        ensRegistry.seedOwner(PARENT_NODE, address(0));
        vm.expectRevert(SetupMERAENSParent.NameWrapperRequired.selector);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, RESOLVER, address(0), OWNER);
    }

    function testConfiguresWrappedParentForOwnerAndApprovedOperator() public {
        ensRegistry.seedOwner(PARENT_NODE, address(nameWrapper));
        nameWrapper.seedOwner(PARENT_NODE, OWNER);
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, RESOLVER, address(nameWrapper), OWNER);
        assertEq(nameWrapper.resolver(PARENT_NODE), RESOLVER);

        nameWrapper.setApprovalForAll(OWNER, OPERATOR, true);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(0xCAFE), address(nameWrapper), OPERATOR
        );
        assertEq(nameWrapper.resolver(PARENT_NODE), address(0xCAFE));

        nameWrapper.setApprovalForAll(OWNER, OPERATOR, false);
        nameWrapper.approve(PARENT_NODE, OPERATOR);
        setupScript.configure(
            IENSRegistry(address(ensRegistry)), PARENT_NODE, address(0xD00D), address(nameWrapper), OPERATOR
        );
        assertEq(nameWrapper.resolver(PARENT_NODE), address(0xD00D));
    }

    function testRejectsUnauthorizedWrappedParentManager() public {
        ensRegistry.seedOwner(PARENT_NODE, address(nameWrapper));
        nameWrapper.seedOwner(PARENT_NODE, OWNER);
        vm.expectRevert(abi.encodeWithSelector(SetupMERAENSParent.UnauthorizedParentManager.selector, OWNER, OPERATOR));
        setupScript.configure(IENSRegistry(address(ensRegistry)), PARENT_NODE, RESOLVER, address(nameWrapper), OPERATOR);
    }
}
