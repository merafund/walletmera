// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.34;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {MERAWalletLoginRegistryConstants} from "./constants/MERAWalletLoginRegistryConstants.sol";
import {MERAWalletLoginRegistryTypes} from "./types/MERAWalletLoginRegistryTypes.sol";
import {IBaseMERAWallet} from "./interfaces/IBaseMERAWallet.sol";
import {IMERALoginAuthorizationVerifier} from "./interfaces/IMERALoginAuthorizationVerifier.sol";
import {IMERAWalletLoginRegistry} from "./interfaces/IMERAWalletLoginRegistry.sol";
import {IMERAWalletLoginRegistryErrors} from "./interfaces/IMERAWalletLoginRegistryErrors.sol";
import {IMERAWalletLoginRegistryEvents} from "./interfaces/IMERAWalletLoginRegistryEvents.sol";
import {IMERAENSResolver} from "./interfaces/ens/IMERAENSResolver.sol";
import {IMERAENSResolverHooks} from "./interfaces/ens/IMERAENSResolverHooks.sol";
import {IENSRegistry} from "./interfaces/ens/IENSRegistry.sol";

/// @title MERAWalletLoginRegistry
/// @notice Stores MERA login ownership and the factories allowed to register new logins.
contract MERAWalletLoginRegistry is
    IMERAWalletLoginRegistry,
    IMERAWalletLoginRegistryEvents,
    IMERAWalletLoginRegistryErrors,
    Ownable
{
    struct ENSRecord {
        address owner;
        address resolver;
        uint64 ttl;
    }

    /// @notice Authorization verifier used by satellite registrations and migration replays.
    address public override authorizationVerifier;
    /// @notice Operating mode selected permanently at deployment.
    MERAWalletLoginRegistryTypes.RegistryMode public immutable override REGISTRY_MODE;
    /// @notice ENS namehash of the externally managed parent domain.
    bytes32 public immutable override PARENT_NODE;
    /// @notice Resolver assigned to newly created login and service nodes.
    address public override defaultResolver;
    /// @notice Restricted operator allowed to create direct service nodes below {PARENT_NODE}.
    address public override serviceOperator;
    /// @notice Whether a factory address may register logins.
    mapping(address factory => bool allowed) public override isFactory;
    /// @notice Stored registration commitments as `committedAt + 1`; zero means absent.
    mapping(bytes32 commitment => uint256 committedAt) public override commitments;
    /// @notice Wallet registered for each login hash.
    mapping(bytes32 loginHash => address wallet) public override walletByLoginHash;
    /// @notice Login hash registered for each wallet.
    mapping(address wallet => bytes32 loginHash) public override loginHashByWallet;
    /// @notice Wallet registered for each immutable wallet identity.
    mapping(bytes32 walletId => address wallet) public override walletByWalletId;
    /// @notice Immutable identity assigned to each wallet.
    mapping(address wallet => bytes32 walletId) public override walletIdByWallet;
    /// @notice Referrer login hash recorded for each login hash.
    mapping(bytes32 loginHash => bytes32 referrerLoginHash) public override referrerLoginHashByLoginHash;
    /// @notice Pending migration data by old login hash.
    mapping(bytes32 oldLoginHash => MERAWalletLoginRegistryTypes.PendingLoginMigration migration)
        public
        override pendingLoginMigrationByOldLoginHash;
    /// @notice Expiry timestamp for each pending migration; zero means absent.
    mapping(bytes32 oldLoginHash => uint256 expiresAt) public override pendingLoginMigrationExpiresAtByOldLoginHash;
    /// @notice Next registry-wide authorization nonce for canonical migration replays on a satellite registry.
    uint256 public override satelliteMigrationNonce;
    mapping(bytes32 loginHash => string login) private _loginByHash;
    mapping(bytes32 node => ENSRecord record) private _ensRecords;
    mapping(address nodeOwner => mapping(address operator => bool approved)) private _ensOperatorApprovals;
    mapping(bytes32 node => bool registeredLogin) private _loginNodes;
    /// @inheritdoc IMERAWalletLoginRegistry
    mapping(bytes32 label => bool allowed) public override isServiceLabelAllowed;

    /// @notice Base paid-login price.
    uint256 public override baseLoginPrice = MERAWalletLoginRegistryConstants.DEFAULT_BASE_LOGIN_PRICE;
    /// @notice Multiplier applied to shorter paid logins.
    uint256 public override loginPriceMultiplier = MERAWalletLoginRegistryConstants.DEFAULT_LOGIN_PRICE_MULTIPLIER;

    modifier onlyFactory() {
        _onlyFactory();
        _;
    }

    modifier onlyCanonical() {
        _requireCanonical();
        _;
    }

    modifier onlySatellite() {
        _requireSatellite();
        _;
    }

    constructor(
        address initialOwner,
        MERAWalletLoginRegistryTypes.RegistryMode registryMode,
        bytes32 parentNode,
        address initialServiceOperator
    ) Ownable(initialOwner) {
        require(parentNode != bytes32(0), InvalidParentNode());
        REGISTRY_MODE = registryMode;
        PARENT_NODE = parentNode;
        serviceOperator = initialServiceOperator;
        _ensRecords[parentNode].owner = initialOwner;
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function addFactory(address factory) external override onlyOwner {
        require(factory != address(0), InvalidAddress());
        isFactory[factory] = true;
        emit FactoryAdded(factory);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function setAuthorizationVerifier(address newVerifier) external override onlyOwner {
        if (newVerifier != address(0)) {
            require(newVerifier.code.length != 0, InvalidAddress());
        }
        address previousVerifier = authorizationVerifier;
        authorizationVerifier = newVerifier;
        emit AuthorizationVerifierUpdated(previousVerifier, newVerifier);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function setDefaultResolver(address newResolver) external override onlyOwner {
        require(_isCompatibleResolver(newResolver), InvalidAddress());
        address previousResolver = defaultResolver;
        defaultResolver = newResolver;
        emit DefaultResolverUpdated(previousResolver, newResolver);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function setServiceOperator(address newOperator) external override onlyOwner {
        address previousOperator = serviceOperator;
        serviceOperator = newOperator;
        emit ServiceOperatorUpdated(previousOperator, newOperator);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function setServiceLabelAllowed(bytes32 label, bool allowed) external override onlyOwner onlyCanonical {
        isServiceLabelAllowed[label] = allowed;
        emit ServiceLabelAllowed(label, allowed);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function setBaseLoginPrice(uint256 newBaseLoginPrice) external override onlyOwner onlyCanonical {
        require(
            newBaseLoginPrice >= MERAWalletLoginRegistryConstants.MIN_BASE_LOGIN_PRICE
                && newBaseLoginPrice <= MERAWalletLoginRegistryConstants.MAX_BASE_LOGIN_PRICE,
            InvalidBaseLoginPrice()
        );
        uint256 previousPrice = baseLoginPrice;
        baseLoginPrice = newBaseLoginPrice;
        emit BaseLoginPriceUpdated(previousPrice, newBaseLoginPrice);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function setLoginPriceMultiplier(uint256 newMultiplier) external override onlyOwner onlyCanonical {
        require(
            newMultiplier >= MERAWalletLoginRegistryConstants.MIN_LOGIN_PRICE_MULTIPLIER
                && newMultiplier <= MERAWalletLoginRegistryConstants.MAX_LOGIN_PRICE_MULTIPLIER,
            InvalidLoginPriceMultiplier()
        );
        uint256 previousMultiplier = loginPriceMultiplier;
        loginPriceMultiplier = newMultiplier;
        emit LoginPriceMultiplierUpdated(previousMultiplier, newMultiplier);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function withdraw() external override onlyOwner {
        uint256 amount = address(this).balance;
        require(amount != 0, NothingToWithdraw());

        address to = owner();
        (bool ok,) = payable(to).call{value: amount}("");
        require(ok, WithdrawFailed());

        emit EthWithdrawn(to, amount);
    }

    /// @inheritdoc IENSRegistry
    function owner(bytes32 node) public view override returns (address) {
        return _ensRecords[node].owner;
    }

    /// @inheritdoc IENSRegistry
    function resolver(bytes32 node) external view override returns (address) {
        if (_loginNodes[node]) {
            return defaultResolver;
        }
        return _ensRecords[node].resolver;
    }

    /// @inheritdoc IENSRegistry
    function ttl(bytes32 node) external view override returns (uint64) {
        return _ensRecords[node].ttl;
    }

    /// @inheritdoc IENSRegistry
    function recordExists(bytes32 node) external view override returns (bool) {
        return owner(node) != address(0);
    }

    /// @inheritdoc IENSRegistry
    function isApprovedForAll(address nodeOwner, address operator) external view override returns (bool) {
        return _ensOperatorApprovals[nodeOwner][operator];
    }

    /// @inheritdoc IENSRegistry
    function setApprovalForAll(address operator, bool approved) external override onlyCanonical {
        _ensOperatorApprovals[msg.sender][operator] = approved;
        emit ApprovalForAll(msg.sender, operator, approved);
    }

    /// @inheritdoc IENSRegistry
    function setOwner(bytes32 node, address newOwner) external override onlyCanonical {
        _requireNodeAuthorised(node);
        _requireMutableNode(node);
        _setNodeOwner(node, newOwner);
    }

    /// @inheritdoc IENSRegistry
    function setResolver(bytes32 node, address newResolver) external override onlyCanonical {
        _requireNodeAuthorised(node);
        _requireMutableNode(node);
        _ensRecords[node].resolver = newResolver;
        emit NewResolver(node, newResolver);
    }

    /// @inheritdoc IENSRegistry
    function setTTL(bytes32 node, uint64 newTTL) external override onlyCanonical {
        _requireNodeAuthorised(node);
        _ensRecords[node].ttl = newTTL;
        emit NewTTL(node, newTTL);
    }

    /// @inheritdoc IENSRegistry
    function setRecord(bytes32 node, address newOwner, address newResolver, uint64 newTTL)
        external
        override
        onlyCanonical
    {
        _requireNodeAuthorised(node);
        _requireMutableNode(node);
        _ensRecords[node].resolver = newResolver;
        _ensRecords[node].ttl = newTTL;
        emit NewResolver(node, newResolver);
        emit NewTTL(node, newTTL);
        _setNodeOwner(node, newOwner);
    }

    /// @inheritdoc IENSRegistry
    function setSubnodeOwner(bytes32 node, bytes32 label, address newOwner)
        external
        override
        onlyCanonical
        returns (bytes32 subnode)
    {
        _requireNodeAuthorised(node);
        subnode = _subnode(node, label);
        _requireMutableNode(subnode);
        _ensRecords[subnode].owner = newOwner;
        emit NewOwner(node, label, newOwner);
    }

    /// @inheritdoc IENSRegistry
    function setSubnodeRecord(bytes32 node, bytes32 label, address newOwner, address newResolver, uint64 newTTL)
        external
        override
        onlyCanonical
    {
        _requireNodeAuthorised(node);
        bytes32 subnode = _subnode(node, label);
        _requireMutableNode(subnode);
        _ensRecords[subnode] = ENSRecord({owner: newOwner, resolver: newResolver, ttl: newTTL});
        emit NewOwner(node, label, newOwner);
        emit NewResolver(subnode, newResolver);
        emit NewTTL(subnode, newTTL);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function registerServiceDomain(bytes32 label, address nodeOwner, address target, uint64 nodeTTL)
        external
        override
        onlyCanonical
        returns (bytes32 node)
    {
        require(msg.sender == Ownable.owner() || msg.sender == serviceOperator, UnauthorizedServiceOperator());
        if (msg.sender == serviceOperator && msg.sender != Ownable.owner()) {
            require(isServiceLabelAllowed[label], ServiceLabelNotAllowed());
            delete isServiceLabelAllowed[label];
            emit ServiceLabelAllowed(label, false);
        }
        require(nodeOwner != address(0), InvalidAddress());
        node = _subnode(PARENT_NODE, label);
        require(owner(node) == address(0), NodeAlreadyExists());

        address nodeResolver = defaultResolver;
        require(nodeResolver != address(0), DefaultResolverNotSet());
        _ensRecords[node] = ENSRecord({owner: nodeOwner, resolver: nodeResolver, ttl: nodeTTL});
        IMERAENSResolver(nodeResolver).setAddrFromRegistry(node, target);

        emit NewOwner(PARENT_NODE, label, nodeOwner);
        emit NewResolver(node, nodeResolver);
        emit NewTTL(node, nodeTTL);
        emit ServiceDomainRegistered(node, label, nodeOwner, target);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function commit(bytes32 commitment) external override onlyCanonical {
        require(commitments[commitment] == 0, CommitmentAlreadyExists());
        commitments[commitment] = block.timestamp + 1;
        emit LoginCommitmentMade(commitment, block.timestamp);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function registerLogin(MERAWalletLoginRegistryTypes.RegistrationParams calldata registration)
        external
        payable
        override
        onlyFactory
    {
        address loginResolver = defaultResolver;
        require(loginResolver != address(0), DefaultResolverNotSet());
        require(registration.wallet != address(0), InvalidAddress());
        bytes32 loginHash = _requireLoginHash(registration.login);
        bool isSatellite = REGISTRY_MODE == MERAWalletLoginRegistryTypes.RegistryMode.Satellite;
        require(registration.walletId != bytes32(0), InvalidWalletId());
        if (!isSatellite) {
            require(registration.walletId == loginHash, InvalidWalletId());
        }
        bytes32 referrerLoginHash = bytes32(0);
        if (isSatellite) {
            require(bytes(registration.referrerLogin).length == 0, SatelliteReferralNotAllowed());
        } else {
            referrerLoginHash = _requireReferrerLoginHash(loginHash, registration.referrerLogin);
        }
        require(walletByLoginHash[loginHash] == address(0), LoginAlreadyRegistered());
        bytes32 loginNode = _subnode(PARENT_NODE, loginHash);
        require(owner(loginNode) == address(0), NodeAlreadyExists());
        require(loginHashByWallet[registration.wallet] == bytes32(0), AddressAlreadyHasLogin());
        require(
            walletByWalletId[registration.walletId] == address(0)
                && walletIdByWallet[registration.wallet] == bytes32(0),
            InvalidWalletId()
        );

        if (isSatellite) {
            _validateSatelliteRegistration(registration, loginHash);
        } else {
            _consumeCanonicalRegistrationCommitment(registration, referrerLoginHash);
        }

        walletByLoginHash[loginHash] = registration.wallet;
        loginHashByWallet[registration.wallet] = loginHash;
        walletByWalletId[registration.walletId] = registration.wallet;
        walletIdByWallet[registration.wallet] = registration.walletId;
        referrerLoginHashByLoginHash[loginHash] = referrerLoginHash;
        _loginByHash[loginHash] = registration.login;
        _loginNodes[loginNode] = true;
        _ensRecords[loginNode] = ENSRecord({owner: registration.wallet, resolver: loginResolver, ttl: uint64(0)});

        emit LoginRegistered(loginHash, registration.login, registration.wallet, msg.sender);
        emit WalletIdentityRegistered(registration.walletId, registration.wallet);
        emit LoginReferralRecorded(loginHash, referrerLoginHash, registration.referrerLogin);
        emit NewOwner(PARENT_NODE, loginHash, registration.wallet);
        emit NewResolver(loginNode, loginResolver);
        IMERAENSResolver(loginResolver).syncLoginAddrFromRegistry(loginNode);
    }

    function _validateSatelliteRegistration(
        MERAWalletLoginRegistryTypes.RegistrationParams calldata registration,
        bytes32 loginHash
    ) private view {
        require(msg.value == 0, InvalidPayment());
        address verifier = authorizationVerifier;
        require(verifier != address(0), AuthorizationVerifierNotSet());
        MERAWalletLoginRegistryTypes.RegistrationValidationParams memory registrationValidation =
            MERAWalletLoginRegistryTypes.RegistrationValidationParams({
                registry: address(this),
                factory: msg.sender,
                loginHash: loginHash,
                walletId: registration.walletId,
                login: registration.login,
                wallet: registration.wallet,
                initParamsHash: registration.initParamsHash,
                deadline: registration.deadline,
                authorization: registration.authorization
            });
        // The view hook compiles to STATICCALL, so verifier code cannot mutate registry state or reenter writes.
        IMERALoginAuthorizationVerifier(verifier).validateRegistration(registrationValidation);
    }

    function _consumeCanonicalRegistrationCommitment(
        MERAWalletLoginRegistryTypes.RegistrationParams calldata registration,
        bytes32 referrerLoginHash
    ) private {
        require(msg.value == _priceOfValidatedLength(bytes(registration.login).length), InvalidPayment());
        bytes32 commitment = _makeCommitment(
            registration.login,
            registration.walletId,
            registration.wallet,
            msg.sender,
            registration.initParamsHash,
            registration.secret,
            registration.deadline,
            keccak256(registration.authorization),
            referrerLoginHash
        );
        uint256 committedAtPlusOne = commitments[commitment];
        require(committedAtPlusOne != 0, CommitmentNotFound());
        uint256 committedAt = committedAtPlusOne - 1;
        require(
            block.timestamp >= committedAt + MERAWalletLoginRegistryConstants.MIN_COMMITMENT_AGE, CommitmentTooNew()
        );
        require(
            block.timestamp <= committedAt + MERAWalletLoginRegistryConstants.MAX_COMMITMENT_AGE, CommitmentExpired()
        );
        delete commitments[commitment];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function setReferrer(string calldata referrerLogin) external override onlyCanonical {
        bytes32 loginHash = loginHashByWallet[msg.sender];
        require(loginHash != bytes32(0), LoginNotOwned());
        require(referrerLoginHashByLoginHash[loginHash] == bytes32(0), ReferrerAlreadySet());

        // Reuses validation: non-empty, registered, not self-referral.
        bytes32 referrerLoginHash = _requireReferrerLoginHash(loginHash, referrerLogin);
        require(referrerLoginHash != bytes32(0), EmptyLogin());

        referrerLoginHashByLoginHash[loginHash] = referrerLoginHash;

        emit LoginReferralRecorded(loginHash, referrerLoginHash, referrerLogin);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function applyAuthorizedLoginMigration(
        string calldata oldLogin,
        string calldata newLogin,
        uint256 deadline,
        bytes calldata authorization
    ) external override onlySatellite {
        bytes32 oldLoginHash = _requireLoginHash(oldLogin);
        bytes32 newLoginHash = _requireLoginHash(newLogin);
        require(oldLoginHash != newLoginHash, LoginAlreadyRegistered());

        address previousWallet = walletByLoginHash[oldLoginHash];
        address newWallet = walletByLoginHash[newLoginHash];
        require(
            previousWallet != address(0) && newWallet != address(0) && previousWallet != newWallet
                && loginHashByWallet[previousWallet] == oldLoginHash && loginHashByWallet[newWallet] == newLoginHash,
            LoginMigrationStale()
        );
        _requireMatchingGuardianAndEmergency(previousWallet, newWallet);

        uint256 nonce;
        {
            address verifier = authorizationVerifier;
            require(verifier != address(0), AuthorizationVerifierNotSet());
            nonce = satelliteMigrationNonce;
            MERAWalletLoginRegistryTypes.MigrationValidationParams memory migrationValidation =
                MERAWalletLoginRegistryTypes.MigrationValidationParams({
                    registry: address(this),
                    oldLoginHash: oldLoginHash,
                    newLoginHash: newLoginHash,
                    previousWallet: previousWallet,
                    newWallet: newWallet,
                    nonce: nonce,
                    deadline: deadline,
                    authorization: authorization
                });
            // The view hook compiles to STATICCALL, so verifier code cannot mutate registry state or reenter writes.
            IMERALoginAuthorizationVerifier(verifier).validateMigration(migrationValidation);
            satelliteMigrationNonce = nonce + 1;
        }

        emit CanonicalLoginMigrationApplied(oldLoginHash, newLoginHash, previousWallet, newWallet, nonce);
        emit LoginMigrationConfirmed(oldLoginHash, oldLogin, newLoginHash, newLogin, previousWallet, newWallet);
        _swapLoginOwnership(oldLoginHash, oldLogin, newLoginHash, newLogin, previousWallet, newWallet);
    }

    /// @notice Requests an exchange of the logins currently owned by the caller and `newWallet`.
    function requestLoginMigration(string calldata oldLogin, string calldata newLogin, address newWallet)
        external
        override
        onlyCanonical
    {
        require(newWallet != address(0), InvalidAddress());
        require(newWallet != msg.sender, SameWallet());
        bytes32 oldLoginHash = _requireLoginHash(oldLogin);
        bytes32 newLoginHash = _requireLoginHash(newLogin);
        require(oldLoginHash != newLoginHash, LoginAlreadyRegistered());
        require( // LCOV_EXCL_BR_LINE
            walletByLoginHash[oldLoginHash] == msg.sender && walletByLoginHash[newLoginHash] == newWallet
                && loginHashByWallet[newWallet] == newLoginHash,
            LoginNotOwned()
        );
        MERAWalletLoginRegistryTypes.PendingLoginMigration memory pendingMigration =
            pendingLoginMigrationByOldLoginHash[oldLoginHash];
        require(
            pendingMigration.previousWallet == address(0) || _isLoginMigrationExpired(oldLoginHash),
            LoginMigrationAlreadyPending()
        );

        _requireMatchingGuardianAndEmergency(msg.sender, newWallet);

        pendingLoginMigrationByOldLoginHash[oldLoginHash] = MERAWalletLoginRegistryTypes.PendingLoginMigration({
            previousWallet: msg.sender, newWallet: newWallet, newLoginHash: newLoginHash
        });
        pendingLoginMigrationExpiresAtByOldLoginHash[oldLoginHash] =
            block.timestamp + MERAWalletLoginRegistryConstants.LOGIN_MIGRATION_TTL;

        emit LoginMigrationRequested(oldLoginHash, oldLogin, newLoginHash, newLogin, msg.sender, newWallet);
    }

    /// @notice Cancels a pending login exchange as the requesting wallet.
    function cancelLoginMigration(string calldata oldLogin) external override onlyCanonical {
        bytes32 oldLoginHash = _requireLoginHash(oldLogin);
        MERAWalletLoginRegistryTypes.PendingLoginMigration memory migration =
            pendingLoginMigrationByOldLoginHash[oldLoginHash];
        require(migration.previousWallet != address(0), LoginMigrationNotFound());
        require(msg.sender == migration.previousWallet, LoginMigrationNotRequester());

        _clearPendingLoginMigration(oldLoginHash);

        emit LoginMigrationCancelled(
            oldLoginHash, oldLogin, migration.newLoginHash, migration.previousWallet, migration.newWallet
        );
    }

    /// @notice Confirms a pending login exchange as the other wallet.
    function confirmLoginMigration(string calldata oldLogin) external override onlyCanonical {
        bytes32 oldLoginHash = _requireLoginHash(oldLogin);
        MERAWalletLoginRegistryTypes.PendingLoginMigration memory migration =
            pendingLoginMigrationByOldLoginHash[oldLoginHash];
        require(
            migration.previousWallet != address(0) && !_isLoginMigrationExpired(oldLoginHash), LoginMigrationNotFound()
        );
        require(msg.sender == migration.newWallet, LoginMigrationNotConfirmingWallet());

        address previousWallet = migration.previousWallet;
        address newWallet = migration.newWallet;
        bytes32 newLoginHash = migration.newLoginHash;
        // Both registrations must still match the request before the final login swap.
        require(
            walletByLoginHash[oldLoginHash] == previousWallet && walletByLoginHash[newLoginHash] == newWallet
                && loginHashByWallet[previousWallet] == oldLoginHash && loginHashByWallet[newWallet] == newLoginHash,
            LoginMigrationStale()
        );

        _requireMatchingGuardianAndEmergency(previousWallet, newWallet);

        string memory newLogin = _loginByHash[newLoginHash];

        _clearPendingLoginMigration(oldLoginHash);

        emit LoginMigrationConfirmed(oldLoginHash, oldLogin, newLoginHash, newLogin, previousWallet, newWallet);
        _swapLoginOwnership(oldLoginHash, oldLogin, newLoginHash, newLogin, previousWallet, newWallet);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function priceOf(string calldata login) external view override returns (uint256) {
        _requireLoginHash(login);
        if (REGISTRY_MODE == MERAWalletLoginRegistryTypes.RegistryMode.Satellite) {
            return 0;
        }
        return _priceOfValidatedLength(bytes(login).length);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function walletOf(string calldata login) external view override returns (address) {
        if (bytes(login).length == 0) {
            return address(0);
        }
        return walletByLoginHash[_loginHash(login)];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function loginOf(address wallet) external view override returns (string memory) {
        return _loginByHash[loginHashByWallet[wallet]];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function loginByHash(bytes32 loginHash) external view override returns (string memory) {
        return _loginByHash[loginHash];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function walletIdOf(string calldata login) external view override returns (bytes32) {
        if (bytes(login).length == 0) {
            return bytes32(0);
        }
        return walletIdByWallet[walletByLoginHash[_loginHash(login)]];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function referrerLoginHashOf(string calldata login) external view override returns (bytes32) {
        if (bytes(login).length == 0) {
            return bytes32(0);
        }
        return referrerLoginHashByLoginHash[_loginHash(login)];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function referrerLoginOf(string calldata login) external view override returns (string memory) {
        if (bytes(login).length == 0) {
            return "";
        }
        return _loginByHash[referrerLoginHashByLoginHash[_loginHash(login)]];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function validateLogin(string calldata login) external pure override returns (bytes32) {
        return _requireLoginHash(login);
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function nodeOf(string calldata login) external view override returns (bytes32) {
        return _subnode(PARENT_NODE, _requireLoginHash(login));
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function isLoginNode(bytes32 node) external view override returns (bool) {
        return _loginNodes[node];
    }

    /// @inheritdoc IMERAWalletLoginRegistry
    function makeCommitment(
        string calldata login,
        bytes32 walletId,
        address wallet,
        address factory,
        bytes32 initParamsHash,
        bytes32 secret,
        uint256 deadline,
        bytes32 authorizationHash,
        string calldata referrerLogin
    ) external pure override returns (bytes32) {
        return _makeCommitment(
            login,
            walletId,
            wallet,
            factory,
            initParamsHash,
            secret,
            deadline,
            authorizationHash,
            _optionalLoginHash(referrerLogin)
        );
    }

    function _requireReferrerLoginHash(bytes32 loginHash, string calldata referrerLogin)
        private
        view
        returns (bytes32 referrerLoginHash)
    {
        referrerLoginHash = _optionalLoginHash(referrerLogin);
        if (referrerLoginHash == bytes32(0)) {
            return bytes32(0);
        }
        require(referrerLoginHash != loginHash, SelfReferral());
        require(walletByLoginHash[referrerLoginHash] != address(0), ReferrerLoginNotRegistered());
    }

    function _priceOfValidatedLength(uint256 length) private view returns (uint256) {
        if (length > MERAWalletLoginRegistryConstants.PAID_LOGIN_MAX_LENGTH) {
            return 0;
        }
        uint256 exponent = MERAWalletLoginRegistryConstants.PAID_LOGIN_MAX_LENGTH - length;
        return baseLoginPrice * (loginPriceMultiplier ** exponent);
    }

    function _onlyFactory() private view {
        require(isFactory[msg.sender], UnauthorizedFactory());
    }

    function _requireNodeAuthorised(bytes32 node) private view {
        address nodeOwner = owner(node);
        require(
            nodeOwner != address(0) && (msg.sender == nodeOwner || _ensOperatorApprovals[nodeOwner][msg.sender]),
            UnauthorizedNodeOperation()
        );
    }

    function _requireMutableNode(bytes32 node) private view {
        require(!_loginNodes[node], ProtectedLoginNode());
    }

    function _setNodeOwner(bytes32 node, address newOwner) private {
        _ensRecords[node].owner = newOwner;
        emit Transfer(node, newOwner);
    }

    function _isCompatibleResolver(address candidate) private view returns (bool) {
        if (candidate.code.length == 0) return false;
        (bool registryOk, bytes memory registryData) = candidate.staticcall(abi.encodeWithSignature("LOGIN_REGISTRY()"));
        if (!registryOk || registryData.length < 32 || abi.decode(registryData, (address)) != address(this)) {
            return false;
        }
        (bool interfaceOk, bytes memory interfaceData) =
            candidate.staticcall(abi.encodeWithSignature("supportsInterface(bytes4)", bytes4(0x9061b923)));
        if (!interfaceOk || interfaceData.length < 32 || !abi.decode(interfaceData, (bool))) return false;
        (interfaceOk, interfaceData) = candidate.staticcall(
            abi.encodeWithSignature("supportsInterface(bytes4)", type(IMERAENSResolverHooks).interfaceId)
        );
        return interfaceOk && interfaceData.length >= 32 && abi.decode(interfaceData, (bool));
    }

    function _subnode(bytes32 node, bytes32 label) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(node, label));
    }

    function _requireCanonical() private view {
        require(REGISTRY_MODE == MERAWalletLoginRegistryTypes.RegistryMode.Canonical, CanonicalRegistryOnly());
    }

    function _requireSatellite() private view {
        require(REGISTRY_MODE == MERAWalletLoginRegistryTypes.RegistryMode.Satellite, SatelliteRegistryOnly());
    }

    function _isLoginMigrationExpired(bytes32 oldLoginHash) private view returns (bool) {
        uint256 expiresAt = pendingLoginMigrationExpiresAtByOldLoginHash[oldLoginHash];
        return expiresAt != 0 && block.timestamp > expiresAt;
    }

    function _clearPendingLoginMigration(bytes32 oldLoginHash) private {
        delete pendingLoginMigrationByOldLoginHash[oldLoginHash];
        delete pendingLoginMigrationExpiresAtByOldLoginHash[oldLoginHash];
    }

    function _swapLoginOwnership(
        bytes32 oldLoginHash,
        string calldata oldLogin,
        bytes32 newLoginHash,
        string memory newLogin,
        address previousWallet,
        address newWallet
    ) private {
        walletByLoginHash[oldLoginHash] = newWallet;
        walletByLoginHash[newLoginHash] = previousWallet;
        loginHashByWallet[previousWallet] = newLoginHash;
        loginHashByWallet[newWallet] = oldLoginHash;
        bytes32 oldLoginNode = _subnode(PARENT_NODE, oldLoginHash);
        bytes32 newLoginNode = _subnode(PARENT_NODE, newLoginHash);
        _ensRecords[oldLoginNode].owner = newWallet;
        _ensRecords[newLoginNode].owner = previousWallet;

        emit LoginTransferred(oldLoginHash, oldLogin, previousWallet, newWallet);
        emit LoginTransferred(newLoginHash, newLogin, newWallet, previousWallet);
        emit Transfer(oldLoginNode, newWallet);
        emit Transfer(newLoginNode, previousWallet);
        address loginResolver = defaultResolver;
        IMERAENSResolver(loginResolver).syncLoginAddrFromRegistry(oldLoginNode);
        IMERAENSResolver(loginResolver).syncLoginAddrFromRegistry(newLoginNode);
    }

    /// @dev Ensures both wallets share the same guardian and emergency roles before login migration.
    function _requireMatchingGuardianAndEmergency(address previousWallet, address newWallet) private view {
        IBaseMERAWallet prev = IBaseMERAWallet(payable(previousWallet));
        IBaseMERAWallet next = IBaseMERAWallet(payable(newWallet));
        require(
            prev.guardian() == next.guardian() && prev.emergency() == next.emergency(),
            LoginMigrationGuardianEmergencyMismatch()
        );
    }

    function _requireLoginHash(string calldata login) private pure returns (bytes32) {
        bytes calldata loginBytes = bytes(login);
        uint256 length = loginBytes.length;
        require(length != 0, EmptyLogin());
        require(
            length >= MERAWalletLoginRegistryConstants.MIN_LOGIN_LENGTH
                && length <= MERAWalletLoginRegistryConstants.MAX_LOGIN_LENGTH,
            InvalidLoginLength()
        );
        for (uint256 i = 0; i < length; ++i) {
            bytes1 char = loginBytes[i];
            if (char == "-") {
                require(i != 0 && i != length - 1 && loginBytes[i - 1] != "-", InvalidHyphen());
            } else if ((char < "a" || char > "z") && (char < "0" || char > "9")) {
                revert InvalidLoginCharacter();
            }
        }
        return _loginHash(login);
    }

    function _optionalLoginHash(string calldata login) private pure returns (bytes32) {
        if (bytes(login).length == 0) {
            return bytes32(0);
        }
        return _requireLoginHash(login);
    }

    function _makeCommitment(
        string calldata login,
        bytes32 walletId,
        address wallet,
        address factory,
        bytes32 initParamsHash,
        bytes32 secret,
        uint256 deadline,
        bytes32 authorizationHash,
        bytes32 referrerLoginHash
    ) private pure returns (bytes32) {
        require(wallet != address(0) && factory != address(0), InvalidAddress());
        require(walletId != bytes32(0), InvalidWalletId());
        return keccak256(
            abi.encode(
                _requireLoginHash(login),
                walletId,
                wallet,
                factory,
                initParamsHash,
                secret,
                deadline,
                authorizationHash,
                referrerLoginHash
            )
        );
    }

    function _loginHash(string calldata login) private pure returns (bytes32 loginHash) {
        assembly ("memory-safe") {
            let ptr := mload(0x40)
            calldatacopy(ptr, login.offset, login.length)
            loginHash := keccak256(ptr, login.length)
        }
    }
}
