// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Test} from "forge-std/Test.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";
import {BaseMERAWallet} from "../src/BaseMERAWallet.sol";
import {IBaseMERAWalletErrors} from "../src/interfaces/IBaseMERAWalletErrors.sol";
import {IMERAWalletLoginRegistryErrors} from "../src/interfaces/IMERAWalletLoginRegistryErrors.sol";
import {IMERAWalletLoginRegistryEvents} from "../src/interfaces/IMERAWalletLoginRegistryEvents.sol";
import {MERAWalletLoginRegistryConstants} from "../src/constants/MERAWalletLoginRegistryConstants.sol";
import {MERAWalletENSResolver} from "../src/MERAWalletENSResolver.sol";
import {MERAWalletLoginRegistry} from "../src/MERAWalletLoginRegistry.sol";
import {MERALoginSignatureVerifier} from "../src/MERALoginSignatureVerifier.sol";
import {MERAWalletMetaProxyCloneFactory} from "../src/MERAWalletMetaProxyCloneFactory.sol";
import {MERAWalletTypes} from "../src/types/MERAWalletTypes.sol";
import {MERAWalletLoginRegistryTypes} from "../src/types/MERAWalletLoginRegistryTypes.sol";

contract NonPayableOwner {
    // no receive or fallback — rejects any ETH sent to it
    function callWithdraw(MERAWalletLoginRegistry reg) external {
        reg.withdraw();
    }
}

contract Mock1271Authorizer is IERC1271 {
    address internal immutable SIGNER;

    constructor(address signer) {
        SIGNER = signer;
    }

    function isValidSignature(bytes32 hash, bytes memory signature) external view returns (bytes4) {
        return ECDSA.recover(hash, signature) == SIGNER ? IERC1271.isValidSignature.selector : bytes4(0xffffffff);
    }
}

contract MERAWalletMetaProxyCloneFactoryTest is Test {
    BaseMERAWallet internal implementation;
    MERAWalletLoginRegistry internal registry;
    MERAWalletMetaProxyCloneFactory internal factory;

    address internal owner = address(0xAD111);
    address internal primary = address(0xA11CE);
    address internal backup = address(0xB0B);
    address internal emergency = address(0xE911);
    address internal signer = primary;
    address internal guardian = address(0xCAFE);
    bytes32 internal secret = keccak256("secret");
    uint256 internal authorizerPk = 0xA11CE123;
    address internal authorizer;
    bytes32 internal constant WALLET_NAMESPACE = keccak256("WalletMera.Account.test.v2");

    function setUp() public {
        authorizer = vm.addr(authorizerPk);
        implementation = new BaseMERAWallet(address(1), address(2), address(3), address(0), address(0));
        registry = new MERAWalletLoginRegistry(
            owner, MERAWalletLoginRegistryTypes.RegistryMode.Canonical, keccak256("walletmera.eth"), address(0)
        );
        MERAWalletENSResolver ensResolver = new MERAWalletENSResolver(address(registry));
        factory = new MERAWalletMetaProxyCloneFactory(address(implementation), address(registry), WALLET_NAMESPACE);

        vm.prank(owner);
        registry.setDefaultResolver(address(ensResolver));
        vm.prank(owner);
        registry.addFactory(address(factory));
    }

    /// @dev Satellite registrations: free + IMERALoginAuthorizationVerifier for every valid login length.
    function _satelliteRegistryAndFactory()
        internal
        returns (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac)
    {
        reg = new MERAWalletLoginRegistry(
            owner, MERAWalletLoginRegistryTypes.RegistryMode.Satellite, keccak256("walletmera.eth"), address(0)
        );
        fac = new MERAWalletMetaProxyCloneFactory(address(implementation), address(reg), WALLET_NAMESPACE);
        MERAWalletENSResolver ensResolver = new MERAWalletENSResolver(address(reg));
        vm.prank(owner);
        reg.setDefaultResolver(address(ensResolver));
        vm.prank(owner);
        reg.addFactory(address(fac));
    }

    function _params() internal view returns (MERAWalletTypes.WalletInitParams memory p) {
        p = MERAWalletTypes.WalletInitParams({
            initialPrimary: primary,
            initialBackup: backup,
            initialEmergency: emergency,
            initialSigner: signer,
            initialGuardian: guardian
        });
    }

    function _walletId(string memory login) internal pure returns (bytes32) {
        return keccak256(bytes(login));
    }

    function _initParamsHash(MERAWalletTypes.WalletInitParams memory p) internal pure returns (bytes32) {
        return keccak256(abi.encode(p));
    }

    function _registrationParams(string memory login, bytes32 walletId, address wallet, bytes32 initParamsHash)
        internal
        view
        returns (MERAWalletLoginRegistryTypes.RegistrationParams memory registration)
    {
        registration.login = login;
        registration.walletId = walletId;
        registration.wallet = wallet;
        registration.initParamsHash = initParamsHash;
        registration.secret = secret;
        registration.deadline = 0;
        registration.authorization = "";
        registration.referrerLogin = "";
    }

    function _commit(string memory login, MERAWalletTypes.WalletInitParams memory p)
        internal
        returns (address predicted)
    {
        bytes32 walletId = _walletId(login);
        predicted = factory.predictWallet(walletId);
        registry.commit(
            registry.makeCommitment(
                login, walletId, predicted, address(factory), _initParamsHash(p), secret, 0, keccak256(""), ""
            )
        );
        skip(MERAWalletLoginRegistryConstants.MIN_COMMITMENT_AGE);
    }

    function _deployCommitted(string memory login, MERAWalletTypes.WalletInitParams memory p)
        internal
        returns (address wallet)
    {
        _commit(login, p);
        wallet = factory.deployWallet{value: registry.priceOf(login)}(login, _walletId(login), p, secret, 0, "", "");
    }

    function _commitWithReferrer(
        string memory login,
        MERAWalletTypes.WalletInitParams memory p,
        string memory referrerLogin
    ) internal returns (address predicted) {
        bytes32 walletId = _walletId(login);
        predicted = factory.predictWallet(walletId);
        registry.commit(
            registry.makeCommitment(
                login,
                walletId,
                predicted,
                address(factory),
                _initParamsHash(p),
                secret,
                0,
                keccak256(""),
                referrerLogin
            )
        );
        skip(MERAWalletLoginRegistryConstants.MIN_COMMITMENT_AGE);
    }

    function _deployCommittedWithReferrer(
        string memory login,
        MERAWalletTypes.WalletInitParams memory p,
        string memory referrerLogin
    ) internal returns (address wallet) {
        _commitWithReferrer(login, p, referrerLogin);
        wallet = factory.deployWallet{value: registry.priceOf(login)}(
            login, _walletId(login), p, secret, 0, "", referrerLogin
        );
    }

    function _signAuthorization(
        MERALoginSignatureVerifier verifier,
        string memory login,
        address wallet,
        MERAWalletTypes.WalletInitParams memory p,
        uint256 deadline
    ) internal view returns (bytes memory) {
        return _signAuthorization(registry, factory, verifier, login, wallet, p, deadline);
    }

    function _signAuthorization(
        MERAWalletLoginRegistry reg,
        MERAWalletMetaProxyCloneFactory fac,
        MERALoginSignatureVerifier verifier,
        string memory login,
        address wallet,
        MERAWalletTypes.WalletInitParams memory p,
        uint256 deadline
    ) internal view returns (bytes memory) {
        return _signAuthorizationAtEpoch(reg, fac, verifier, login, wallet, p, reg.parentEpoch(), deadline);
    }

    function _signAuthorizationAtEpoch(
        MERAWalletLoginRegistry reg,
        MERAWalletMetaProxyCloneFactory fac,
        MERALoginSignatureVerifier verifier,
        string memory login,
        address wallet,
        MERAWalletTypes.WalletInitParams memory p,
        uint256 registrationEpoch,
        uint256 deadline
    ) internal view returns (bytes memory) {
        bytes32 digest = verifier.hashAuthorization(
            address(reg),
            address(fac),
            keccak256(bytes(login)),
            _walletId(login),
            wallet,
            _initParamsHash(p),
            registrationEpoch,
            deadline
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(authorizerPk, digest);
        return abi.encodePacked(registrationEpoch, r, s, v);
    }

    function _configuredSatelliteRegistryAndFactory()
        internal
        returns (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier)
    {
        (reg, fac) = _satelliteRegistryAndFactory();
        verifier = new MERALoginSignatureVerifier(authorizer);
        MERAWalletENSResolver ensResolver = new MERAWalletENSResolver(address(reg));
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));
        vm.prank(owner);
        reg.setDefaultResolver(address(ensResolver));
    }

    function _deployAuthorizedSatelliteWallet(
        MERAWalletLoginRegistry reg,
        MERAWalletMetaProxyCloneFactory fac,
        MERALoginSignatureVerifier verifier,
        string memory login,
        MERAWalletTypes.WalletInitParams memory p
    ) internal returns (address wallet) {
        wallet = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signAuthorization(reg, fac, verifier, login, wallet, p, deadline);
        wallet = fac.deployWallet(login, _walletId(login), p, secret, deadline, authorization, "");
    }

    function _signMigrationAuthorization(
        MERAWalletLoginRegistry reg,
        MERALoginSignatureVerifier verifier,
        string memory oldLogin,
        string memory newLogin,
        uint256 deadline
    ) internal view returns (bytes memory) {
        bytes32 oldLoginHash = keccak256(bytes(oldLogin));
        bytes32 newLoginHash = keccak256(bytes(newLogin));
        bytes32 digest = verifier.hashMigrationAuthorization(
            address(reg),
            oldLoginHash,
            newLoginHash,
            reg.walletByLoginHash(oldLoginHash),
            reg.walletByLoginHash(newLoginHash),
            reg.satelliteMigrationNonce(),
            deadline
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(authorizerPk, digest);
        return abi.encodePacked(r, s, v);
    }

    function _signParentNodeMigrationAuthorization(
        MERAWalletLoginRegistry reg,
        MERALoginSignatureVerifier verifier,
        bytes32 previousParentNode,
        bytes32 newParentNode,
        uint256 newParentEpoch,
        uint256 deadline
    ) internal view returns (bytes memory) {
        bytes32 digest = verifier.hashParentNodeMigrationAuthorization(
            address(reg), previousParentNode, newParentNode, newParentEpoch, reg.parentNodeChangeNonce(), deadline
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(authorizerPk, digest);
        return abi.encodePacked(r, s, v);
    }

    function _signParentNodeStatusAuthorization(
        MERAWalletLoginRegistry reg,
        MERALoginSignatureVerifier verifier,
        bytes32 targetParentNode,
        bool enabled,
        uint256 deadline
    ) internal view returns (bytes memory) {
        bytes32 digest = verifier.hashParentNodeStatusAuthorization(
            address(reg),
            reg.parentNode(),
            targetParentNode,
            enabled,
            reg.parentEpoch(),
            reg.parentNodeChangeNonce(),
            deadline
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(authorizerPk, digest);
        return abi.encodePacked(r, s, v);
    }

    function test_predict_matches_openzeppelin_prediction() public view {
        string memory login = "alice";
        bytes32 walletId = _walletId(login);
        bytes32 expectedSalt = keccak256(abi.encode(WALLET_NAMESPACE, walletId));
        address expected = Clones.predictDeterministicAddress(address(implementation), expectedSalt, address(factory));

        assertEq(factory.walletSalt(walletId), expectedSalt);
        assertEq(factory.predictWallet(walletId), expected);
    }

    function test_predict_does_not_change_when_controller_params_change() public {
        string memory login = "alice";
        MERAWalletTypes.WalletInitParams memory p1 = _params();
        MERAWalletTypes.WalletInitParams memory p2 = _params();
        p2.initialBackup = address(0xBEEF);
        address predicted = factory.predictWallet(_walletId(login));

        assertNotEq(_initParamsHash(p1), _initParamsHash(p2));
        assertEq(_deployCommitted(login, p2), predicted);
        assertEq(BaseMERAWallet(payable(predicted)).backup(), p2.initialBackup);
    }

    function test_predict_zero_wallet_id_reverts() public {
        vm.expectRevert(MERAWalletMetaProxyCloneFactory.InvalidWalletIdentity.selector);
        factory.predictWallet(bytes32(0));
    }

    function test_wallet_salt_zero_wallet_id_reverts() public {
        vm.expectRevert(MERAWalletMetaProxyCloneFactory.InvalidWalletIdentity.selector);
        factory.walletSalt(bytes32(0));
    }

    function test_hash_init_params_matches_abi_encoding() public view {
        MERAWalletTypes.WalletInitParams memory p = _params();

        assertEq(factory.hashInitParams(p), keccak256(abi.encode(p)));
    }

    function test_deploy_registers_wallet_initializes_roles_and_matches_predict() public {
        string memory login = "bob";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address predicted = factory.predictWallet(_walletId(login));

        _commit(login, p);
        vm.expectEmit(true, true, true, true);
        emit MERAWalletMetaProxyCloneFactory.WalletDeployed(
            keccak256(bytes(login)), _walletId(login), predicted, login, _initParamsHash(p)
        );
        address deployed =
            factory.deployWallet{value: registry.priceOf(login)}(login, _walletId(login), p, secret, 0, "", "");

        assertEq(deployed, predicted);
        assertEq(registry.walletOf(login), deployed);
        assertEq(registry.walletByLoginHash(keccak256(bytes(login))), deployed);
        assertEq(registry.loginHashByWallet(deployed), keccak256(bytes(login)));
        assertEq(registry.walletByWalletId(_walletId(login)), deployed);
        assertEq(registry.walletIdByWallet(deployed), _walletId(login));
        assertEq(registry.walletIdOf(login), _walletId(login));
        assertEq(registry.loginOf(deployed), login);

        BaseMERAWallet wallet = BaseMERAWallet(payable(deployed));
        assertEq(wallet.primary(), primary);
        assertEq(wallet.backup(), backup);
        assertEq(wallet.emergency(), emergency);
        assertEq(wallet.eip1271Signer(), signer);
        assertEq(wallet.guardian(), guardian);
        assertTrue(wallet.isLifeController(emergency));
        assertEq(wallet.lastLifeHeartbeatAt(), block.timestamp);
    }

    function test_deploy_with_referrer_records_referral_and_getters() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("alice", p);
        address bobWallet = _deployCommittedWithReferrer("bob", p, "alice");
        bytes32 bobLoginHash = keccak256(bytes("bob"));
        bytes32 aliceLoginHash = keccak256(bytes("alice"));

        assertEq(registry.walletOf("bob"), bobWallet);
        assertEq(registry.referrerLoginHashByLoginHash(bobLoginHash), aliceLoginHash);
        assertEq(registry.referrerLoginHashOf("bob"), aliceLoginHash);
        assertEq(registry.referrerLoginOf("bob"), "alice");
    }

    function test_deploy_without_referrer_records_zero_referral() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("alice", p);

        assertEq(registry.referrerLoginHashByLoginHash(keccak256(bytes("alice"))), bytes32(0));
        assertEq(registry.referrerLoginHashOf("alice"), bytes32(0));
        assertEq(registry.referrerLoginOf("alice"), "");
    }

    function test_deploy_with_unknown_referrer_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "bob";
        _commitWithReferrer(login, p, "alice");

        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ReferrerLoginNotRegistered.selector);
        factory.deployWallet{value: price}(login, _walletId(login), p, secret, 0, "", "alice");
    }

    function test_deploy_with_self_referrer_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "alice";
        _commitWithReferrer(login, p, login);

        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.SelfReferral.selector);
        factory.deployWallet{value: price}(login, _walletId(login), p, secret, 0, "", login);
    }

    function test_setReferrer_records_referral_after_registration() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        address aliceWallet = _deployCommitted("alice", p);
        address bobWallet = _deployCommitted("bob", p);
        bytes32 bobLoginHash = keccak256(bytes("bob"));
        bytes32 aliceLoginHash = keccak256(bytes("alice"));

        // Sanity: Bob has no referrer yet.
        assertEq(registry.referrerLoginHashByLoginHash(bobLoginHash), bytes32(0));

        vm.expectEmit(true, true, false, true);
        emit IMERAWalletLoginRegistryEvents.LoginReferralRecorded(bobLoginHash, aliceLoginHash, "alice");
        vm.prank(bobWallet);
        registry.setReferrer("alice");

        assertEq(registry.referrerLoginHashByLoginHash(bobLoginHash), aliceLoginHash);
        assertEq(registry.referrerLoginOf("bob"), "alice");
        // Alice's own referrer remains untouched.
        assertEq(registry.referrerLoginHashByLoginHash(keccak256(bytes("alice"))), bytes32(0));
        aliceWallet; // silence unused-var
    }

    function test_setReferrer_reverts_when_caller_has_no_login() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("alice", p);

        vm.prank(address(0xDEADBEEF));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginNotOwned.selector);
        registry.setReferrer("alice");
    }

    function test_setReferrer_reverts_when_referrer_already_set() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("alice", p);
        _deployCommitted("carol", p);
        address bobWallet = _deployCommittedWithReferrer("bob", p, "alice");

        vm.prank(bobWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ReferrerAlreadySet.selector);
        registry.setReferrer("carol");
    }

    function test_setReferrer_reverts_on_second_call() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("alice", p);
        _deployCommitted("carol", p);
        address bobWallet = _deployCommitted("bob", p);

        vm.prank(bobWallet);
        registry.setReferrer("alice");

        vm.prank(bobWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ReferrerAlreadySet.selector);
        registry.setReferrer("carol");
    }

    function test_setReferrer_reverts_on_self_referral() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        address aliceWallet = _deployCommitted("alice", p);

        vm.prank(aliceWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.SelfReferral.selector);
        registry.setReferrer("alice");
    }

    function test_setReferrer_reverts_on_unknown_referrer() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        address bobWallet = _deployCommitted("bob", p);

        vm.prank(bobWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.ReferrerLoginNotRegistered.selector);
        registry.setReferrer("alice");
    }

    function test_setReferrer_reverts_on_empty_referrer() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        address bobWallet = _deployCommitted("bob", p);

        vm.prank(bobWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.EmptyLogin.selector);
        registry.setReferrer("");
    }

    function test_deploy_with_different_referrer_than_commitment_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("alice", p);
        _deployCommitted("carol", p);
        string memory login = "bob";
        _commitWithReferrer(login, p, "alice");

        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentNotFound.selector);
        factory.deployWallet{value: price}(login, _walletId(login), p, secret, 0, "", "carol");
    }

    function test_registry_migration_keeps_historical_referral_attribution() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("alice", p);
        address bobWallet = _deployCommittedWithReferrer("bob", p, "alice");
        address carolWallet = _deployCommitted("carol", p);

        vm.prank(bobWallet);
        registry.requestLoginMigration("bob", "carol", carolWallet);
        vm.prank(carolWallet);
        registry.confirmLoginMigration("bob");

        assertEq(registry.walletOf("bob"), carolWallet);
        assertEq(registry.walletOf("carol"), bobWallet);
        assertEq(registry.referrerLoginHashByLoginHash(keccak256(bytes("bob"))), keccak256(bytes("alice")));
        assertEq(registry.referrerLoginOf("bob"), "alice");
        assertEq(registry.referrerLoginHashByLoginHash(keccak256(bytes("carol"))), bytes32(0));
    }

    function test_deploy_twice_same_login_reverts() public {
        string memory login = "carol";
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted(login, p);

        uint256 price = registry.priceOf(login);
        vm.expectRevert(MERAWalletMetaProxyCloneFactory.LoginAlreadyRegistered.selector);
        factory.deployWallet{value: price}(login, _walletId(login), p, secret, 0, "", "");
    }

    function test_deploy_zero_wallet_id_reverts_before_cloning() public {
        MERAWalletTypes.WalletInitParams memory p = _params();

        vm.expectRevert(MERAWalletMetaProxyCloneFactory.InvalidWalletIdentity.selector);
        factory.deployWallet("alice", bytes32(0), p, secret, 0, "", "");

        assertEq(registry.walletOf("alice"), address(0));
        assertEq(registry.walletByWalletId(bytes32(0)), address(0));
    }

    function test_registry_migrates_login_to_new_wallet_after_confirmation() public {
        string memory login = "carol";
        string memory newLogin = "carol-new";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);
        bytes32 deployedWalletId = registry.walletIdByWallet(deployed);
        bytes32 newWalletId = registry.walletIdByWallet(newWallet);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);
        vm.expectEmit(true, true, true, true);
        emit IMERAWalletLoginRegistryEvents.LoginTransferred(keccak256(bytes(login)), login, deployed, newWallet);
        vm.prank(newWallet);
        registry.confirmLoginMigration(login);

        assertEq(registry.walletOf(login), newWallet);
        assertEq(registry.walletOf(newLogin), deployed);
        assertEq(registry.loginHashByWallet(deployed), keccak256(bytes(newLogin)));
        assertEq(registry.loginHashByWallet(newWallet), keccak256(bytes(login)));
        assertEq(registry.loginOf(deployed), newLogin);
        assertEq(registry.loginOf(newWallet), login);
        assertEq(registry.walletIdByWallet(deployed), deployedWalletId);
        assertEq(registry.walletIdByWallet(newWallet), newWalletId);
        assertEq(registry.walletIdOf(login), newWalletId);
        assertEq(registry.walletIdOf(newLogin), deployedWalletId);
    }

    function test_canonical_commitment_binds_active_initialization_state() public {
        string memory login = "state-bound";
        MERAWalletTypes.WalletInitParams memory committedParams = _params();
        MERAWalletTypes.WalletInitParams memory substitutedParams = _params();
        substitutedParams.initialBackup = address(0xBEEF);
        _commit(login, committedParams);
        uint256 price = registry.priceOf(login);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentNotFound.selector);
        factory.deployWallet{value: price}(login, _walletId(login), substitutedParams, secret, 0, "", "");

        assertEq(factory.predictWallet(_walletId(login)).code.length, 0);
        assertEq(registry.walletOf(login), address(0));
    }

    function test_canonical_registration_rejects_noncanonical_wallet_id() public {
        string memory login = "wallet-id";
        MERAWalletTypes.WalletInitParams memory p = _params();
        uint256 price = registry.priceOf(login);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidWalletId.selector);
        factory.deployWallet{value: price}(login, keccak256("different identity"), p, secret, 0, "", "");
    }

    function test_registry_migration_request_reverts_when_not_current_wallet() public {
        string memory login = "carol";
        string memory newLogin = "carol-new";
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginNotOwned.selector);
        registry.requestLoginMigration(login, newLogin, newWallet);
    }

    function test_registry_migration_confirm_reverts_without_pending_request() public {
        string memory login = "carol";
        string memory newLogin = "carol-new";
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(newWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationNotFound.selector);
        registry.confirmLoginMigration(login);
    }

    function test_registry_migration_confirm_reverts_from_wrong_wallet() public {
        string memory login = "carol";
        string memory newLogin = "carol-new";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);

        vm.prank(address(0x123456));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationNotConfirmingWallet.selector);
        registry.confirmLoginMigration(login);
    }

    function test_registry_migration_cancel_by_requester_clears_pending_request() public {
        string memory login = "cancel-a";
        string memory newLogin = "cancel-b";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);

        vm.expectEmit(true, true, true, true);
        emit IMERAWalletLoginRegistryEvents.LoginMigrationCancelled(
            keccak256(bytes(login)), login, keccak256(bytes(newLogin)), deployed, newWallet
        );
        vm.prank(deployed);
        registry.cancelLoginMigration(login);

        (address previousWallet, address confirmingWallet, bytes32 newLoginHash) =
            registry.pendingLoginMigrationByOldLoginHash(keccak256(bytes(login)));
        assertEq(previousWallet, address(0));
        assertEq(confirmingWallet, address(0));
        assertEq(newLoginHash, bytes32(0));
        assertEq(registry.pendingLoginMigrationExpiresAtByOldLoginHash(keccak256(bytes(login))), 0);
    }

    function test_registry_migration_cancel_reverts_without_pending_request() public {
        string memory login = "cancel-x";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);

        vm.prank(deployed);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationNotFound.selector);
        registry.cancelLoginMigration(login);
    }

    function test_registry_migration_cancel_reverts_from_non_requester() public {
        string memory login = "cancel-a";
        string memory newLogin = "cancel-b";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);

        vm.prank(newWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationNotRequester.selector);
        registry.cancelLoginMigration(login);
    }

    function test_registry_migration_can_be_requested_again_after_cancel() public {
        string memory login = "cancel-a";
        string memory newLogin = "cancel-b";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);
        vm.prank(deployed);
        registry.cancelLoginMigration(login);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);

        (address previousWallet, address confirmingWallet, bytes32 newLoginHash) =
            registry.pendingLoginMigrationByOldLoginHash(keccak256(bytes(login)));
        assertEq(previousWallet, deployed);
        assertEq(confirmingWallet, newWallet);
        assertEq(newLoginHash, keccak256(bytes(newLogin)));
        assertGt(registry.pendingLoginMigrationExpiresAtByOldLoginHash(keccak256(bytes(login))), block.timestamp);
    }

    function test_registry_migration_confirm_reverts_after_expiry() public {
        string memory login = "expire-a";
        string memory newLogin = "expire-b";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);

        skip(MERAWalletLoginRegistryConstants.LOGIN_MIGRATION_TTL + 1);

        vm.prank(newWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationNotFound.selector);
        registry.confirmLoginMigration(login);
    }

    function test_registry_migration_can_be_requested_again_after_expiry() public {
        string memory login = "expire-a";
        string memory newLogin = "expire-b";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);
        uint256 firstExpiresAt = registry.pendingLoginMigrationExpiresAtByOldLoginHash(keccak256(bytes(login)));

        skip(MERAWalletLoginRegistryConstants.LOGIN_MIGRATION_TTL + 1);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);

        (address previousWallet, address confirmingWallet, bytes32 newLoginHash) =
            registry.pendingLoginMigrationByOldLoginHash(keccak256(bytes(login)));
        assertEq(previousWallet, deployed);
        assertEq(confirmingWallet, newWallet);
        assertEq(newLoginHash, keccak256(bytes(newLogin)));
        assertGt(registry.pendingLoginMigrationExpiresAtByOldLoginHash(keccak256(bytes(login))), firstExpiresAt);
    }

    function test_registry_migration_reverts_when_already_pending_and_not_expired() public {
        string memory login = "pending-a";
        string memory newLogin = "pending-b";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        address newWallet = _deployCommitted(newLogin, p);

        vm.prank(deployed);
        registry.requestLoginMigration(login, newLogin, newWallet);

        vm.prank(deployed);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationAlreadyPending.selector);
        registry.requestLoginMigration(login, newLogin, newWallet);
    }

    function test_registry_migration_reverts_when_guardian_emergency_differ() public {
        string memory oldLogin = "mig-old";
        string memory newLogin = "mig-new";
        MERAWalletTypes.WalletInitParams memory pOld = _params();
        MERAWalletTypes.WalletInitParams memory pNew = _params();
        pNew.initialGuardian = address(0xBEEF01);

        address oldWallet = _deployCommitted(oldLogin, pOld);
        address newWallet = _deployCommitted(newLogin, pNew);

        vm.prank(oldWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationGuardianEmergencyMismatch.selector);
        registry.requestLoginMigration(oldLogin, newLogin, newWallet);
    }

    function test_registry_only_factory_can_register_login() public {
        uint256 price = registry.priceOf("mallory");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.UnauthorizedFactory.selector);
        registry.registerLogin{value: price}(
            _registrationParams("mallory", _walletId("mallory"), address(0x123456), bytes32(0))
        );
    }

    function test_registry_owner_controls_factories() public {
        address otherFactory = address(0xFAc70);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(this)));
        registry.addFactory(otherFactory);

        vm.prank(owner);
        registry.addFactory(otherFactory);

        assertTrue(registry.isFactory(otherFactory));
    }

    function test_empty_login_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        vm.expectRevert(IMERAWalletLoginRegistryErrors.EmptyLogin.selector);
        factory.deployWallet("", _walletId(""), p, secret, 0, "", "");
    }

    /// @dev Empty login is rejected in the registry; counterfactual prediction still works for off-chain tooling.
    function test_predict_empty_login_matches_openzeppelin_prediction() public view {
        bytes32 walletId = _walletId("");
        address expected =
            Clones.predictDeterministicAddress(address(implementation), factory.walletSalt(walletId), address(factory));
        assertEq(factory.predictWallet(walletId), expected);
    }

    function test_registry_walletOf_empty_returns_zero() public view {
        assertEq(registry.walletOf(""), address(0));
    }

    function test_underpay_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        _commit(login, p);
        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidPayment.selector);
        factory.deployWallet{value: price - 1 wei}(login, _walletId(login), p, secret, 0, "", "");
    }

    function test_overpay_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        _commit(login, p);
        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidPayment.selector);
        factory.deployWallet{value: price + 1 wei}(login, _walletId(login), p, secret, 0, "", "");
    }

    function test_initialize_twice_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted("erin", p);

        vm.expectRevert(IBaseMERAWalletErrors.AlreadyInitialized.selector);
        BaseMERAWallet(payable(deployed)).initialize(p);
    }

    function test_constructor_reverts_for_implementation_without_code() public {
        vm.expectRevert(MERAWalletMetaProxyCloneFactory.WalletImplementationNotDeployed.selector);
        new MERAWalletMetaProxyCloneFactory(address(0x1234), address(registry), WALLET_NAMESPACE);
    }

    function test_constructor_reverts_for_registry_without_code() public {
        vm.expectRevert(MERAWalletMetaProxyCloneFactory.LoginRegistryNotDeployed.selector);
        new MERAWalletMetaProxyCloneFactory(address(implementation), address(0x1234), WALLET_NAMESPACE);
    }

    function test_constructor_reverts_for_zero_wallet_namespace() public {
        vm.expectRevert(MERAWalletMetaProxyCloneFactory.InvalidWalletIdentity.selector);
        new MERAWalletMetaProxyCloneFactory(address(implementation), address(registry), bytes32(0));
    }

    function test_registry_prices_short_logins_and_makes_long_logins_free() public view {
        assertEq(registry.priceOf("abc"), 500 ether);
        assertEq(registry.priceOf("abcd"), 50 ether);
        assertEq(registry.priceOf("abcde"), 5 ether);
        assertEq(registry.priceOf("abcdefgh"), 0.005 ether);
        assertEq(registry.priceOf("abcdefghi"), 0.0005 ether);
        assertEq(registry.priceOf("abcdefghij"), 0);
    }

    function test_setBaseLoginPrice_owner_updates_within_bounds() public {
        vm.prank(owner);
        registry.setBaseLoginPrice(0.001 ether);
        assertEq(registry.baseLoginPrice(), 0.001 ether);
        assertEq(registry.priceOf("abcdefghi"), 0.001 ether);
        assertEq(registry.priceOf("abc"), 1000 ether);
    }

    function test_setBaseLoginPrice_reverts_below_min() public {
        uint256 tooLow = MERAWalletLoginRegistryConstants.MIN_BASE_LOGIN_PRICE - 1;
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidBaseLoginPrice.selector);
        registry.setBaseLoginPrice(tooLow);
    }

    function test_setBaseLoginPrice_reverts_above_max() public {
        uint256 tooHigh = MERAWalletLoginRegistryConstants.MAX_BASE_LOGIN_PRICE + 1;
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidBaseLoginPrice.selector);
        registry.setBaseLoginPrice(tooHigh);
    }

    function test_setLoginPriceMultiplier_owner_updates_within_bounds() public {
        vm.prank(owner);
        registry.setLoginPriceMultiplier(2);
        assertEq(registry.loginPriceMultiplier(), 2);
        assertEq(registry.priceOf("abc"), registry.baseLoginPrice() * (2 ** 6));
    }

    function test_setLoginPriceMultiplier_reverts_below_min() public {
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginPriceMultiplier.selector);
        registry.setLoginPriceMultiplier(1);
    }

    function test_setLoginPriceMultiplier_reverts_above_max() public {
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginPriceMultiplier.selector);
        registry.setLoginPriceMultiplier(11);
    }

    function test_setLoginPriceMultiplier_reverts_not_owner() public {
        vm.prank(primary);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, primary));
        registry.setLoginPriceMultiplier(5);
    }

    function test_setBaseLoginPrice_reverts_not_owner() public {
        vm.prank(primary);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, primary));
        registry.setBaseLoginPrice(0.01 ether);
    }

    /// @dev Paid registrations accumulate ETH on the registry; owner can withdraw the full balance.
    function test_withdraw_owner_receives_full_balance() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted("abcdefghi", p);
        _deployCommitted("jklmnopqr", p);

        uint256 price = registry.priceOf("abcdefghi");
        uint256 total = price * 2;
        assertEq(address(registry).balance, total);

        uint256 ownerBalBefore = owner.balance;
        vm.expectEmit(true, false, false, true);
        emit IMERAWalletLoginRegistryEvents.EthWithdrawn(owner, total);
        vm.prank(owner);
        registry.withdraw();

        assertEq(address(registry).balance, 0);
        assertEq(owner.balance, ownerBalBefore + total);
    }

    function test_withdraw_reverts_when_balance_zero() public {
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.NothingToWithdraw.selector);
        registry.withdraw();
    }

    function test_withdraw_reverts_not_owner() public {
        vm.prank(primary);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, primary));
        registry.withdraw();
    }

    function test_registry_accepts_ensip15_ascii_subset() public view {
        assertEq(registry.validateLogin("abc"), keccak256(bytes("abc")));
        assertEq(registry.validateLogin("abc123"), keccak256(bytes("abc123")));
        assertEq(registry.validateLogin("abc-def"), keccak256(bytes("abc-def")));
        assertEq(registry.validateLogin("a-b"), keccak256(bytes("a-b")));
    }

    function test_registry_rejects_invalid_login_characters_and_shapes() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginLength.selector);
        registry.validateLogin("ab");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginLength.selector);
        registry.priceOf("ab");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginLength.selector);
        registry.validateLogin("abcdefghijklmnopqrstuvwxyz1234567");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginCharacter.selector);
        registry.validateLogin("Alice");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginCharacter.selector);
        registry.validateLogin(unicode"алиса");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginCharacter.selector);
        registry.validateLogin("alice.eth");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidLoginCharacter.selector);
        registry.validateLogin("ab_cd");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidHyphen.selector);
        registry.validateLogin("ab--cd");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidHyphen.selector);
        registry.validateLogin("-abc");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidHyphen.selector);
        registry.validateLogin("abc-");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidHyphen.selector);
        registry.validateLogin("a--bc");
    }

    function test_register_without_commit_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        uint256 price = registry.priceOf("dave");
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentNotFound.selector);
        factory.deployWallet{value: price}("dave", _walletId("dave"), p, secret, 0, "", "");
    }

    function test_reveal_before_minimum_age_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = factory.predictWallet(_walletId(login));
        registry.commit(
            registry.makeCommitment(
                login, _walletId(login), predicted, address(factory), _initParamsHash(p), secret, 0, keccak256(""), ""
            )
        );

        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentTooNew.selector);
        factory.deployWallet{value: price}(login, _walletId(login), p, secret, 0, "", "");
    }

    function test_reveal_after_maximum_age_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = factory.predictWallet(_walletId(login));
        registry.commit(
            registry.makeCommitment(
                login, _walletId(login), predicted, address(factory), _initParamsHash(p), secret, 0, keccak256(""), ""
            )
        );
        skip(MERAWalletLoginRegistryConstants.MAX_COMMITMENT_AGE + 1);

        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentExpired.selector);
        factory.deployWallet{value: price}(login, _walletId(login), p, secret, 0, "", "");
    }

    function test_wrong_secret_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = factory.predictWallet(_walletId(login));
        registry.commit(
            registry.makeCommitment(
                login, _walletId(login), predicted, address(factory), _initParamsHash(p), secret, 0, keccak256(""), ""
            )
        );
        skip(MERAWalletLoginRegistryConstants.MIN_COMMITMENT_AGE);

        uint256 price = registry.priceOf(login);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentNotFound.selector);
        factory.deployWallet{value: price}(login, _walletId(login), p, keccak256("wrong"), 0, "", "");
    }

    function test_commitment_is_deleted_after_successful_registration() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        bytes32 commitment = registry.makeCommitment(
            login,
            _walletId(login),
            factory.predictWallet(_walletId(login)),
            address(factory),
            _initParamsHash(p),
            secret,
            0,
            keccak256(""),
            ""
        );
        registry.commit(commitment);
        skip(MERAWalletLoginRegistryConstants.MIN_COMMITMENT_AGE);
        factory.deployWallet{value: registry.priceOf(login)}(login, _walletId(login), p, secret, 0, "", "");

        assertEq(registry.commitments(commitment), 0);
    }

    function test_satellite_mode_requires_valid_authorization() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(authorizer);
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signAuthorization(reg, fac, verifier, login, predicted, p, deadline);

        address deployed = fac.deployWallet(login, _walletId(login), p, secret, deadline, authorization, "");
        assertEq(deployed, predicted);
    }

    function test_satellite_mode_rejects_missing_authorization() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(authorizer);
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        fac.deployWallet(login, _walletId(login), p, secret, 0, "", "");
    }

    function test_satellite_mode_rejects_expired_authorization() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(authorizer);
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 30 seconds;
        bytes memory authorization = _signAuthorization(reg, fac, verifier, login, predicted, p, deadline);
        vm.warp(deadline + 1);

        vm.expectRevert(MERALoginSignatureVerifier.AuthorizationExpired.selector);
        fac.deployWallet(login, _walletId(login), p, secret, deadline, authorization, "");
    }

    function test_satellite_mode_accepts_eip1271_authorizer() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        Mock1271Authorizer mockAuthorizer = new Mock1271Authorizer(authorizer);
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(address(mockAuthorizer));
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signAuthorization(reg, fac, verifier, login, predicted, p, deadline);

        address deployed = fac.deployWallet(login, _walletId(login), p, secret, deadline, authorization, "");
        assertEq(deployed, predicted);
    }

    function test_deploy_long_login_requires_commit_but_no_payment() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "abcdefghij";
        address predicted = factory.predictWallet(_walletId(login));

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentNotFound.selector);
        factory.deployWallet(login, _walletId(login), p, secret, 0, "", "");

        _commit(login, p);
        vm.expectEmit(true, true, true, true);
        emit MERAWalletMetaProxyCloneFactory.WalletDeployed(
            keccak256(bytes(login)), _walletId(login), predicted, login, _initParamsHash(p)
        );
        address deployed = factory.deployWallet(login, _walletId(login), p, secret, 0, "", "");

        assertEq(deployed, predicted);
        assertEq(registry.walletOf(login), deployed);
    }

    function test_canonical_mode_skips_authorization_verifier_even_when_set() public {
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(authorizer);
        vm.prank(owner);
        registry.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        _commit(login, p);

        address deployed =
            factory.deployWallet{value: registry.priceOf(login)}(login, _walletId(login), p, secret, 0, "", "");
        assertEq(deployed, factory.predictWallet(_walletId(login)));
    }

    function test_satellite_mode_reverts_without_verifier() public {
        (, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";

        vm.expectRevert(IMERAWalletLoginRegistryErrors.AuthorizationVerifierNotSet.selector);
        fac.deployWallet(login, _walletId(login), p, secret, 0, "", "");
    }

    function test_satellite_mode_rejects_nonzero_value() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(authorizer);
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signAuthorization(reg, fac, verifier, login, predicted, p, deadline);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidPayment.selector);
        fac.deployWallet{value: 1 wei}(login, _walletId(login), p, secret, deadline, authorization, "");
    }

    function test_verifier_constructor_zero_authorizer_reverts() public {
        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorizer.selector);
        new MERALoginSignatureVerifier(address(0));
    }

    function test_satellite_mode_rejects_invalid_signature() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(authorizer);
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "dave";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        // Build a valid authorization but for a DIFFERENT login hash (wrong signature for this login)
        bytes memory wrongAuthorization = _signAuthorization(reg, fac, verifier, "othername", predicted, p, deadline);

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        fac.deployWallet(login, _walletId(login), p, secret, deadline, wrongAuthorization, "");
    }

    function test_satellite_authorization_binds_active_initialization_state() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory signedParams = _params();
        MERAWalletTypes.WalletInitParams memory substitutedParams = _params();
        substitutedParams.initialPrimary = address(0xA11CE2);
        substitutedParams.initialSigner = substitutedParams.initialPrimary;
        string memory login = "state-bound";
        bytes32 walletId = _walletId(login);
        address predicted = fac.predictWallet(walletId);
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signAuthorization(reg, fac, verifier, login, predicted, signedParams, deadline);

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        fac.deployWallet(login, walletId, substitutedParams, secret, deadline, authorization, "");

        assertEq(predicted.code.length, 0);
        assertEq(reg.walletOf(login), address(0));
    }

    function test_satellite_deploys_current_roles_without_changing_wallet_address() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory currentParams = _params();
        currentParams.initialPrimary = address(0xA11CE2);
        currentParams.initialSigner = currentParams.initialPrimary;
        string memory login = "late-network";
        bytes32 walletId = _walletId(login);
        address predictedBeforeRoleChange = fac.predictWallet(walletId);
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization =
            _signAuthorization(reg, fac, verifier, login, predictedBeforeRoleChange, currentParams, deadline);

        address deployed = fac.deployWallet(login, walletId, currentParams, secret, deadline, authorization, "");

        assertEq(deployed, predictedBeforeRoleChange);
        assertEq(BaseMERAWallet(payable(deployed)).primary(), currentParams.initialPrimary);
        assertEq(BaseMERAWallet(payable(deployed)).eip1271Signer(), currentParams.initialSigner);
    }

    function test_registry_exposes_explicit_modes() public {
        (MERAWalletLoginRegistry satellite,,) = _configuredSatelliteRegistryAndFactory();

        assertEq(uint256(registry.REGISTRY_MODE()), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Canonical));
        assertEq(uint256(satellite.REGISTRY_MODE()), uint256(MERAWalletLoginRegistryTypes.RegistryMode.Satellite));
    }

    function test_satellite_applies_signed_parent_migration_and_legacy_status_in_nonce_order() public {
        (MERAWalletLoginRegistry reg,, MERALoginSignatureVerifier verifier) = _configuredSatelliteRegistryAndFactory();
        bytes32 previousParent = reg.parentNode();
        bytes32 nextParent = keccak256("walletmera-next.eth");
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory migrationAuthorization =
            _signParentNodeMigrationAuthorization(reg, verifier, previousParent, nextParent, 2, deadline);

        reg.applyAuthorizedParentNodeMigration(previousParent, nextParent, 2, deadline, migrationAuthorization);

        assertEq(reg.parentNode(), nextParent);
        assertEq(reg.parentEpoch(), 2);
        assertEq(reg.parentNodeChangeNonce(), 1);
        assertEq(reg.parentNodeRetirementEpoch(previousParent), 1);
        assertEq(
            uint256(reg.parentNodeStatus(previousParent)), uint256(MERAWalletLoginRegistryTypes.ParentNodeStatus.Legacy)
        );
        assertEq(
            uint256(reg.parentNodeStatus(nextParent)), uint256(MERAWalletLoginRegistryTypes.ParentNodeStatus.Active)
        );

        bytes memory statusAuthorization =
            _signParentNodeStatusAuthorization(reg, verifier, previousParent, false, deadline);
        reg.applyAuthorizedLegacyParentNodeStatus(previousParent, false, 2, deadline, statusAuthorization);
        assertFalse(reg.isSupportedParentNode(previousParent));
        assertEq(reg.parentNodeChangeNonce(), 2);
    }

    function test_satellite_parent_status_authorization_binds_current_parent() public {
        (MERAWalletLoginRegistry reg,, MERALoginSignatureVerifier verifier) = _configuredSatelliteRegistryAndFactory();
        bytes32 parentA = reg.parentNode();
        bytes32 parentB = keccak256("walletmera-b.eth");
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory migrationAuthorization =
            _signParentNodeMigrationAuthorization(reg, verifier, parentA, parentB, 2, deadline);
        reg.applyAuthorizedParentNodeMigration(parentA, parentB, 2, deadline, migrationAuthorization);

        bytes32 digest = verifier.hashParentNodeStatusAuthorization(
            address(reg), parentA, parentA, false, reg.parentEpoch(), reg.parentNodeChangeNonce(), deadline
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(authorizerPk, digest);

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedLegacyParentNodeStatus(parentA, false, 2, deadline, abi.encodePacked(r, s, v));
    }

    function test_satellite_accepts_old_epoch_registration_after_parent_migration() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "late-epoch";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory registrationAuthorization =
            _signAuthorizationAtEpoch(reg, fac, verifier, login, predicted, p, 1, deadline);

        bytes32 previousParent = reg.parentNode();
        bytes32 nextParent = keccak256("walletmera-next.eth");
        bytes memory migrationAuthorization =
            _signParentNodeMigrationAuthorization(reg, verifier, previousParent, nextParent, 2, deadline);
        reg.applyAuthorizedParentNodeMigration(previousParent, nextParent, 2, deadline, migrationAuthorization);

        address wallet = fac.deployWallet(login, _walletId(login), p, secret, deadline, registrationAuthorization, "");

        bytes32 loginHash = keccak256(bytes(login));
        assertEq(wallet, predicted);
        assertEq(reg.loginRegistrationEpoch(loginHash), 1);
        assertTrue(reg.isLoginEligibleAtParent(previousParent, loginHash));
        assertTrue(reg.isLoginEligibleAtParent(nextParent, loginHash));
        bytes32 oldAlias = reg.syncLoginNode(previousParent, login);
        assertEq(reg.owner(oldAlias), wallet);
    }

    function test_satellite_rejects_future_registration_epoch() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "future-epoch";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signAuthorizationAtEpoch(reg, fac, verifier, login, predicted, p, 2, deadline);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidParentEpoch.selector);
        fac.deployWallet(login, _walletId(login), p, secret, deadline, authorization, "");
    }

    function test_satellite_parent_authorization_rejects_wrong_chain_expiry_and_stale_nonce() public {
        (MERAWalletLoginRegistry reg,, MERALoginSignatureVerifier verifier) = _configuredSatelliteRegistryAndFactory();
        bytes32 parentA = reg.parentNode();
        bytes32 parentB = keccak256("walletmera-b.eth");
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signParentNodeMigrationAuthorization(reg, verifier, parentA, parentB, 2, deadline);

        bytes32 wrongRegistryDigest = verifier.hashParentNodeMigrationAuthorization(
            address(0xBEEF), parentA, parentB, 2, reg.parentNodeChangeNonce(), deadline
        );
        (uint8 wrongRegistryV, bytes32 wrongRegistryR, bytes32 wrongRegistryS) =
            vm.sign(authorizerPk, wrongRegistryDigest);
        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedParentNodeMigration(
            parentA, parentB, 2, deadline, abi.encodePacked(wrongRegistryR, wrongRegistryS, wrongRegistryV)
        );

        bytes32 wrongParent = keccak256("walletmera-wrong.eth");
        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedParentNodeMigration(parentA, wrongParent, 2, deadline, authorization);

        vm.chainId(block.chainid + 1);
        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedParentNodeMigration(parentA, parentB, 2, deadline, authorization);
        vm.chainId(block.chainid - 1);

        vm.warp(deadline + 1);
        vm.expectRevert(MERALoginSignatureVerifier.AuthorizationExpired.selector);
        reg.applyAuthorizedParentNodeMigration(parentA, parentB, 2, deadline, authorization);
        deadline = deadline + 1 hours;
        authorization = _signParentNodeMigrationAuthorization(reg, verifier, parentA, parentB, 2, deadline);
        reg.applyAuthorizedParentNodeMigration(parentA, parentB, 2, deadline, authorization);

        bytes32 parentC = keccak256("walletmera-c.eth");
        bytes memory staleMigration =
            _signParentNodeMigrationAuthorization(reg, verifier, parentB, parentC, 3, deadline);
        bytes memory disableA = _signParentNodeStatusAuthorization(reg, verifier, parentA, false, deadline);
        reg.applyAuthorizedLegacyParentNodeStatus(parentA, false, 2, deadline, disableA);
        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedParentNodeMigration(parentB, parentC, 3, deadline, staleMigration);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.ParentNodeAuthorizationStale.selector);
        reg.applyAuthorizedParentNodeMigration(parentA, parentC, 3, deadline, "");
    }

    function test_parent_change_entrypoints_are_mode_restricted() public {
        (MERAWalletLoginRegistry satellite,,) = _configuredSatelliteRegistryAndFactory();
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        satellite.proposeParentNode(keccak256("new.eth"));

        bytes32 currentParent = registry.parentNode();
        vm.expectRevert(IMERAWalletLoginRegistryErrors.SatelliteRegistryOnly.selector);
        registry.applyAuthorizedParentNodeMigration(
            currentParent, keccak256("new.eth"), 2, block.timestamp + 1 hours, ""
        );
    }

    function test_satellite_mode_requires_authorization_for_long_login() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac,) = _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        fac.deployWallet("abcdefghij", _walletId("abcdefghij"), p, secret, 0, "", "");

        assertEq(reg.walletOf("abcdefghij"), address(0));
    }

    function test_satellite_mode_accepts_authorized_long_login_without_payment() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();

        address wallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "abcdefghij", p);

        assertEq(reg.walletOf("abcdefghij"), wallet);
        bytes32 node = reg.nodeOf("abcdefghij");
        assertEq(reg.owner(node), wallet);
        assertEq(MERAWalletENSResolver(reg.defaultResolver()).addr(node), wallet);
        assertEq(reg.priceOf("abc"), 0);
        assertEq(reg.priceOf("abcdefghij"), 0);
    }

    function test_satellite_mode_rejects_commit_and_price_configuration() public {
        (MERAWalletLoginRegistry reg,,) = _configuredSatelliteRegistryAndFactory();

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        reg.commit(keccak256("commitment"));

        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        reg.setBaseLoginPrice(MERAWalletLoginRegistryConstants.DEFAULT_BASE_LOGIN_PRICE);

        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        reg.setLoginPriceMultiplier(MERAWalletLoginRegistryConstants.DEFAULT_LOGIN_PRICE_MULTIPLIER);
    }

    function test_satellite_mode_rejects_referral_on_registration() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        string memory login = "alice";
        address predicted = fac.predictWallet(_walletId(login));
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signAuthorization(reg, fac, verifier, login, predicted, p, deadline);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.SatelliteReferralNotAllowed.selector);
        fac.deployWallet(login, _walletId(login), p, secret, deadline, authorization, "partner");
    }

    function test_satellite_mode_rejects_local_referrer_and_migration_flows() public {
        (MERAWalletLoginRegistry reg,,) = _configuredSatelliteRegistryAndFactory();

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        reg.setReferrer("alice");

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        reg.requestLoginMigration("alice", "alice-next", address(0xB0B));

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        reg.cancelLoginMigration("alice");

        vm.expectRevert(IMERAWalletLoginRegistryErrors.CanonicalRegistryOnly.selector);
        reg.confirmLoginMigration("alice");
    }

    function test_canonical_mode_rejects_satellite_migration_replay() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.SatelliteRegistryOnly.selector);
        registry.applyAuthorizedLoginMigration("alice", "alice-next", block.timestamp + 1 hours, "authorization");
    }

    function test_satellite_migration_replay_rejects_same_login() public {
        (MERAWalletLoginRegistry reg,) = _satelliteRegistryAndFactory();

        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginAlreadyRegistered.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice", block.timestamp + 1 hours, "");

        assertEq(reg.satelliteMigrationNonce(), 0);
    }

    function test_satellite_migration_replay_rejects_unregistered_logins() public {
        (MERAWalletLoginRegistry reg,) = _satelliteRegistryAndFactory();

        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationStale.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", block.timestamp + 1 hours, "");

        assertEq(reg.satelliteMigrationNonce(), 0);
    }

    function test_satellite_mode_applies_exact_authorized_canonical_login_swap() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        address previousWallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        address newWallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signMigrationAuthorization(reg, verifier, "alice", "alice-next", deadline);

        reg.applyAuthorizedLoginMigration("alice", "alice-next", deadline, authorization);

        assertEq(reg.walletOf("alice"), newWallet);
        assertEq(reg.walletOf("alice-next"), previousWallet);
        assertEq(reg.loginOf(previousWallet), "alice-next");
        assertEq(reg.loginOf(newWallet), "alice");
        bytes32 oldLoginNode = reg.nodeOf("alice");
        bytes32 newLoginNode = reg.nodeOf("alice-next");
        MERAWalletENSResolver ensResolver = MERAWalletENSResolver(reg.defaultResolver());
        assertEq(reg.owner(oldLoginNode), newWallet);
        assertEq(reg.owner(newLoginNode), previousWallet);
        assertEq(ensResolver.addr(oldLoginNode), newWallet);
        assertEq(ensResolver.addr(newLoginNode), previousWallet);
        assertEq(reg.satelliteMigrationNonce(), 1);
    }

    function test_satellite_migration_replay_requires_configured_verifier() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);

        vm.prank(owner);
        reg.setAuthorizationVerifier(address(0));

        vm.expectRevert(IMERAWalletLoginRegistryErrors.AuthorizationVerifierNotSet.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", block.timestamp + 15 minutes, "");
    }

    function test_satellite_migration_replay_rejects_role_mismatch() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory previousParams = _params();
        MERAWalletTypes.WalletInitParams memory newParams = _params();
        newParams.initialEmergency = address(0xE912);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", previousParams);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", newParams);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationGuardianEmergencyMismatch.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", block.timestamp + 15 minutes, "");
    }

    function test_satellite_migration_replay_accepts_eip1271_authorizer() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac) = _satelliteRegistryAndFactory();
        Mock1271Authorizer mockAuthorizer = new Mock1271Authorizer(authorizer);
        MERALoginSignatureVerifier verifier = new MERALoginSignatureVerifier(address(mockAuthorizer));
        vm.prank(owner);
        reg.setAuthorizationVerifier(address(verifier));

        MERAWalletTypes.WalletInitParams memory p = _params();
        address previousWallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        address newWallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signMigrationAuthorization(reg, verifier, "alice", "alice-next", deadline);

        reg.applyAuthorizedLoginMigration("alice", "alice-next", deadline, authorization);

        assertEq(reg.walletOf("alice"), newWallet);
        assertEq(reg.walletOf("alice-next"), previousWallet);
    }

    function test_satellite_migration_replay_rejects_expired_authorization() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);
        uint256 deadline = block.timestamp + 1 minutes;
        bytes memory authorization = _signMigrationAuthorization(reg, verifier, "alice", "alice-next", deadline);
        vm.warp(deadline + 1);

        vm.expectRevert(MERALoginSignatureVerifier.AuthorizationExpired.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", deadline, authorization);
    }

    function test_satellite_migration_replay_rejects_wrong_chain() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signMigrationAuthorization(reg, verifier, "alice", "alice-next", deadline);
        vm.chainId(block.chainid + 1);

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", deadline, authorization);
    }

    function test_satellite_migration_replay_rejects_reuse() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signMigrationAuthorization(reg, verifier, "alice", "alice-next", deadline);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", deadline, authorization);

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", deadline, authorization);
    }

    function test_satellite_migration_replay_rejects_stale_authorization_after_reverse_cycle() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        address aliceWallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        address nextWallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);
        uint256 deadline = block.timestamp + 15 minutes;

        bytes memory staleAuthorization = _signMigrationAuthorization(reg, verifier, "alice", "alice-next", deadline);
        bytes memory forwardAuthorization = _signMigrationAuthorization(reg, verifier, "alice-next", "alice", deadline);
        reg.applyAuthorizedLoginMigration("alice-next", "alice", deadline, forwardAuthorization);

        bytes memory reverseAuthorization = _signMigrationAuthorization(reg, verifier, "alice-next", "alice", deadline);
        reg.applyAuthorizedLoginMigration("alice-next", "alice", deadline, reverseAuthorization);

        assertEq(reg.walletOf("alice"), aliceWallet);
        assertEq(reg.walletOf("alice-next"), nextWallet);
        assertEq(reg.satelliteMigrationNonce(), 2);

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-next", deadline, staleAuthorization);
    }

    function test_satellite_migration_replay_rejects_different_login_pair() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-next", p);
        _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice-third", p);
        uint256 deadline = block.timestamp + 15 minutes;
        bytes memory authorization = _signMigrationAuthorization(reg, verifier, "alice", "alice-next", deadline);

        vm.expectRevert(MERALoginSignatureVerifier.InvalidAuthorization.selector);
        reg.applyAuthorizedLoginMigration("alice", "alice-third", deadline, authorization);
    }

    function test_registry_addFactory_zero_address_reverts() public {
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.addFactory(address(0));
    }

    function test_registry_setAuthorizationVerifier_eoa_reverts() public {
        vm.prank(owner);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.setAuthorizationVerifier(address(0xDEAD));
    }

    function test_registry_commit_same_twice_reverts() public {
        string memory login = "alice";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address predicted = factory.predictWallet(_walletId(login));
        bytes32 commitment = registry.makeCommitment(
            login, _walletId(login), predicted, address(factory), _initParamsHash(p), secret, 0, keccak256(""), ""
        );
        registry.commit(commitment);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.CommitmentAlreadyExists.selector);
        registry.commit(commitment);
    }

    function test_registry_registerLogin_zero_wallet_reverts() public {
        vm.prank(address(factory));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.registerLogin(_registrationParams("alice", _walletId("alice"), address(0), bytes32(0)));
    }

    function test_registry_registerLogin_zero_wallet_id_reverts() public {
        vm.prank(address(factory));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidWalletId.selector);
        registry.registerLogin(_registrationParams("alice", bytes32(0), address(0x1234), bytes32(0)));
    }

    function test_satellite_registerLogin_duplicate_wallet_id_reverts() public {
        (MERAWalletLoginRegistry reg, MERAWalletMetaProxyCloneFactory fac, MERALoginSignatureVerifier verifier) =
            _configuredSatelliteRegistryAndFactory();
        MERAWalletTypes.WalletInitParams memory p = _params();
        address aliceWallet = _deployAuthorizedSatelliteWallet(reg, fac, verifier, "alice", p);
        bytes32 aliceWalletId = _walletId("alice");
        address rejectedWallet = address(0x1234);

        vm.prank(address(fac));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidWalletId.selector);
        reg.registerLogin(_registrationParams("bob", aliceWalletId, rejectedWallet, bytes32(0)));

        assertEq(reg.walletByWalletId(aliceWalletId), aliceWallet);
        assertEq(reg.walletIdByWallet(aliceWallet), aliceWalletId);
        assertEq(reg.walletOf("bob"), address(0));
        assertEq(reg.walletIdByWallet(rejectedWallet), bytes32(0));
    }

    function test_registry_registerLogin_same_login_twice_reverts() public {
        string memory login = "alice";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);
        assertNotEq(deployed, address(0));

        // Try to register same login again (different wallet)
        address wallet2 = address(0x1234);
        vm.prank(address(factory));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginAlreadyRegistered.selector);
        registry.registerLogin(_registrationParams(login, _walletId(login), wallet2, bytes32(0)));
    }

    function test_registry_registerLogin_wallet_already_has_login_reverts() public {
        string memory login = "alice";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);

        // Try to register a new login for same wallet
        vm.prank(address(factory));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.AddressAlreadyHasLogin.selector);
        registry.registerLogin(_registrationParams("bob", _walletId("bob"), deployed, bytes32(0)));
    }

    function test_registry_registerLogin_long_login_nonzero_value_reverts() public {
        // Long logins (> PAID_LOGIN_MAX_LENGTH=9, <= MAX_LOGIN_LENGTH=32) must have msg.value == 0
        string memory longLogin = "longloginname";
        vm.deal(address(factory), 1 wei);
        vm.prank(address(factory));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidPayment.selector);
        registry.registerLogin{value: 1 wei}(
            _registrationParams(longLogin, _walletId(longLogin), address(0x9999), bytes32(0))
        );
    }

    function test_registry_referrerLoginHashOf_empty_login_returns_zero() public view {
        assertEq(registry.referrerLoginHashOf(""), bytes32(0));
    }

    function test_registry_referrerLoginOf_empty_login_returns_empty() public view {
        assertEq(registry.referrerLoginOf(""), "");
    }

    function test_registry_walletIdOf_empty_login_returns_zero() public view {
        assertEq(registry.walletIdOf(""), bytes32(0));
    }

    function test_registry_requestLoginMigration_zero_newWallet_reverts() public {
        string memory login = "mig-a";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);

        vm.prank(deployed);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.requestLoginMigration(login, "mig-b", address(0));
    }

    function test_registry_requestLoginMigration_same_wallet_reverts() public {
        string memory login = "mig-a";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);

        vm.prank(deployed);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.SameWallet.selector);
        registry.requestLoginMigration(login, "mig-b", deployed);
    }

    function test_registry_requestLoginMigration_same_login_reverts() public {
        string memory login = "mig-a";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);

        vm.prank(deployed);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginAlreadyRegistered.selector);
        registry.requestLoginMigration(login, login, address(0x5678));
    }

    function test_registry_requestLoginMigration_oldLogin_not_owned_reverts() public {
        string memory login = "mig-a";
        MERAWalletTypes.WalletInitParams memory p = _params();
        _deployCommitted(login, p);

        vm.prank(address(0xABCD));
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginNotOwned.selector);
        registry.requestLoginMigration(login, "mig-b", address(0x5678));
    }

    function test_registry_requestLoginMigration_newWallet_doesnt_own_newLogin_reverts() public {
        string memory login = "mig-a";
        MERAWalletTypes.WalletInitParams memory p = _params();
        address deployed = _deployCommitted(login, p);

        vm.prank(deployed);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginNotOwned.selector);
        registry.requestLoginMigration(login, "mig-b", address(0x5678));
    }

    // WithdrawFailed: owner rejects ETH.
    function test_registry_withdrawEth_failedTransfer_reverts() public {
        NonPayableOwner nonPayable = new NonPayableOwner();
        MERAWalletLoginRegistry reg = new MERAWalletLoginRegistry(
            address(nonPayable),
            MERAWalletLoginRegistryTypes.RegistryMode.Canonical,
            keccak256("walletmera.eth"),
            address(0)
        );
        vm.deal(address(reg), 1 ether);

        vm.expectRevert(IMERAWalletLoginRegistryErrors.WithdrawFailed.selector);
        nonPayable.callWithdraw(reg);
    }

    // LoginMigrationAlreadyPending.
    function test_registry_requestLoginMigration_already_pending_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        address aliceWallet = _deployCommitted("pnd-alice", p);
        address bobWallet = _deployCommitted("pnd-bob", p);

        vm.prank(aliceWallet);
        registry.requestLoginMigration("pnd-alice", "pnd-bob", bobWallet);

        vm.prank(aliceWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationAlreadyPending.selector);
        registry.requestLoginMigration("pnd-alice", "pnd-bob", bobWallet);
    }

    // LoginMigrationStale after a newer migration is confirmed.
    function test_registry_confirmLoginMigration_stale_reverts() public {
        MERAWalletTypes.WalletInitParams memory p = _params();
        address aliceWallet = _deployCommitted("stl-alice", p);
        address bobWallet = _deployCommitted("stl-bob", p);
        address charlieWallet = _deployCommitted("stl-charlie", p);

        // Pending migration: alice→bob
        vm.prank(aliceWallet);
        registry.requestLoginMigration("stl-alice", "stl-bob", bobWallet);

        // Pending migration: charlie→alice (charlie gives up "stl-charlie", gets "stl-alice")
        vm.prank(charlieWallet);
        registry.requestLoginMigration("stl-charlie", "stl-alice", aliceWallet);

        // Confirm charlie→alice: walletByLoginHash["stl-alice"] is now charlieWallet
        vm.prank(aliceWallet);
        registry.confirmLoginMigration("stl-charlie");

        // Now alice→bob is stale because the "stl-alice" mapping changed
        vm.prank(bobWallet);
        vm.expectRevert(IMERAWalletLoginRegistryErrors.LoginMigrationStale.selector);
        registry.confirmLoginMigration("stl-alice");
    }

    function test_registry_loginByHash_returnsLogin() public {
        string memory login = "alice";
        MERAWalletTypes.WalletInitParams memory p = _params();
        _commit(login, p);
        factory.deployWallet{value: registry.priceOf(login)}(login, _walletId(login), p, secret, 0, "", "");

        bytes32 hash = keccak256(bytes(login));
        assertEq(registry.loginByHash(hash), login);
    }

    function test_registry_loginByHash_unknownHashReturnsEmpty() public view {
        assertEq(registry.loginByHash(keccak256(bytes("unknown"))), "");
    }

    // makeCommitment is a public pure wrapper around _makeCommitment; both wallet and factory
    // are validated non-zero inside _makeCommitment, not only at the internal call sites.
    function test_registry_makeCommitment_zeroWalletReverts() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.makeCommitment(
            "alice", _walletId("alice"), address(0), address(factory), bytes32(0), bytes32(0), 0, bytes32(0), ""
        );
    }

    function test_registry_makeCommitment_zeroFactoryReverts() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidAddress.selector);
        registry.makeCommitment(
            "alice", _walletId("alice"), address(0x1), address(0), bytes32(0), bytes32(0), 0, bytes32(0), ""
        );
    }

    function test_registry_makeCommitment_zeroWalletIdReverts() public {
        vm.expectRevert(IMERAWalletLoginRegistryErrors.InvalidWalletId.selector);
        registry.makeCommitment(
            "alice", bytes32(0), address(0x1), address(factory), bytes32(0), bytes32(0), 0, bytes32(0), ""
        );
    }
}
