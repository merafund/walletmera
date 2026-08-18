# Copy .env.example to .env and fill in values before running deploy targets.
include .env

export PRIVATE_KEY
export WALLET_MERA_LOGIN_AUTHORIZER_ADDRESS
export WALLET_MERA_GOVERNANCE_ADDRESS
export WALLET_MERA_INITIAL_ENS_PARENT_NODE
export WALLET_MERA_ENS_PARENT_NODE
export WALLET_MERA_SERVICE_OPERATOR_ADDRESS
export WALLET_MERA_ENS_RESOLVER_ADDRESS
export ENS_REGISTRY_ADDRESS
export ENS_NAME_WRAPPER_ADDRESS
export RPC_URL_ETHEREUM
export RPC_URL_POLYGON
export RPC_URL_AMOY
export RPC_URL_BSC
export RPC_URL_BASE
export RPC_URL_ARBITRUM
export RPC_URL_SEPOLIA
export RPC_URL_HARDHAT
export ETHERSCAN_API_KEY

# Legacy checker targets use explorer-specific names; Etherscan V2 accepts the same key for supported chains.
POLYGONSCAN_API_KEY ?= $(ETHERSCAN_API_KEY)
BSCSCAN_API_KEY ?= $(ETHERSCAN_API_KEY)

FORGE ?= forge
SCRIPT := script/DeployMERAWalletMetaProxyCloneFactory.s.sol:DeployMERAWalletMetaProxyCloneFactory
STACK_SCRIPT := script/DeployMERAWalletStack.s.sol:DeployMERAWalletStack
ENS_SETUP_SCRIPT := script/SetupMERAENSParent.s.sol:SetupMERAENSParent

.PHONY: deploy-factory-polygon deploy-factory-amoy deploy-factory-bsc deploy-factory
.PHONY: deploy-stack deploy-stack-ethereum deploy-stack-polygon deploy-stack-bsc deploy-stack-base
.PHONY: deploy-stack-arbitrum deploy-stack-amoy deploy-stack-sepolia deploy-stack-hardhat
.PHONY: setup-ens-parent execute-ens-parent
.PHONY: deploy-meta-proxy-clone-factory deploy-meta-proxy-clone-factory-polygon deploy-meta-proxy-clone-factory-amoy deploy-meta-proxy-clone-factory-bsc
.PHONY: deploy-asset-whitelist-polygon deploy-asset-whitelist-amoy deploy-asset-whitelist-bsc
.PHONY: deploy-whitelist-router-polygon deploy-whitelist-router-amoy deploy-whitelist-router-bsc
.PHONY: deploy-erc20-approve-checker-polygon deploy-erc20-approve-checker-amoy deploy-erc20-approve-checker-bsc
.PHONY: deploy-erc20-transfer-checker-polygon deploy-erc20-transfer-checker-amoy deploy-erc20-transfer-checker-bsc
.PHONY: deploy-target-blacklist-checker-polygon deploy-target-blacklist-checker-amoy deploy-target-blacklist-checker-bsc
.PHONY: deploy-target-whitelist-checker-polygon deploy-target-whitelist-checker-amoy deploy-target-whitelist-checker-bsc
.PHONY: deploy-uniswap-v2-oracle-slippage-checker-polygon deploy-uniswap-v2-oracle-slippage-checker-amoy deploy-uniswap-v2-oracle-slippage-checker-bsc
.PHONY: deploy-factory-asset-whitelist deploy-factory-asset-whitelist-polygon deploy-factory-asset-whitelist-amoy deploy-factory-asset-whitelist-bsc
.PHONY: deploy-factory-erc20-recipient-whitelist deploy-factory-erc20-recipient-whitelist-polygon deploy-factory-erc20-recipient-whitelist-amoy deploy-factory-erc20-recipient-whitelist-bsc
.PHONY: deploy-factory-whitelist-router deploy-factory-whitelist-router-polygon deploy-factory-whitelist-router-amoy deploy-factory-whitelist-router-bsc
.PHONY: deploy-factory-erc20-approve-checker deploy-factory-erc20-approve-checker-polygon deploy-factory-erc20-approve-checker-amoy deploy-factory-erc20-approve-checker-bsc
.PHONY: deploy-factory-erc20-transfer-checker deploy-factory-erc20-transfer-checker-polygon deploy-factory-erc20-transfer-checker-amoy deploy-factory-erc20-transfer-checker-bsc
.PHONY: deploy-factory-target-blacklist-checker deploy-factory-target-blacklist-checker-polygon deploy-factory-target-blacklist-checker-amoy deploy-factory-target-blacklist-checker-bsc
.PHONY: deploy-factory-target-whitelist-checker deploy-factory-target-whitelist-checker-polygon deploy-factory-target-whitelist-checker-amoy deploy-factory-target-whitelist-checker-bsc
.PHONY: deploy-factory-checker-data-oracle-slippage deploy-factory-checker-data-oracle-slippage-polygon deploy-factory-checker-data-oracle-slippage-amoy deploy-factory-checker-data-oracle-slippage-bsc
.PHONY: deploy-factory-uniswap-v2-oracle-slippage deploy-factory-uniswap-v2-oracle-slippage-polygon deploy-factory-uniswap-v2-oracle-slippage-amoy deploy-factory-uniswap-v2-oracle-slippage-bsc
.PHONY: verify-json-base-wallet

# Standard JSON for Polygonscan "Solidity (Standard-Json-Input)" (matches foundry.toml: via_ir, runs 1000, solc 0.8.34).
OUT_VERIFY_JSON_DIR ?= verification
VERIFY_JSON_CHAIN_ID ?= 137
VERIFY_JSON_SOLC := 0.8.34+commit.80d5c536
VERIFY_JSON_COMPILE := --via-ir --optimizer-runs 1000 --evm-version prague --compiler-version $(VERIFY_JSON_SOLC)

VERIFY_JSON_BASE_WALLET_ADDR ?= 0x60F307B4e7E6F26Adf01FF3C647193B98DFA3c57

# BaseMERAWallet constructor tuple; override in .env or set VERIFY_JSON_BASE_WALLET_CTOR to a single ABI-encoded hex string.
VERIFY_JSON_WALLET_PRIMARY ?= 0xb4f0b73CEA9A674aD7EbaEB4DA2e75d3162A17aa
VERIFY_JSON_WALLET_BACKUP ?= $(VERIFY_JSON_WALLET_PRIMARY)
VERIFY_JSON_WALLET_EMERGENCY ?= $(VERIFY_JSON_WALLET_PRIMARY)
VERIFY_JSON_WALLET_SIGNER ?= $(VERIFY_JSON_WALLET_PRIMARY)
VERIFY_JSON_WALLET_GUARDIAN ?= 0x0000000000000000000000000000000000000000

# Shared deploy: set RPC_URL, CHAIN_ID (EIP-155), and optionally VERIFY_API_KEY for --verify.
# Explicit --chain fixes explorer/API targeting; without it, forge script --verify can fail with "No contract bytecode" on L2/sidechains.
# --force avoids forge skipping compile while script artifacts are missing ("Error: No contract bytecode").
deploy-factory:
	$(FORGE) script $(SCRIPT) --force --rpc-url $(RPC_URL) --chain $(CHAIN_ID) --broadcast --private-key $(PRIVATE_KEY) \
		$(if $(strip $(DEPLOY_WITH_GAS_PRICE)),--with-gas-price $(DEPLOY_WITH_GAS_PRICE),) \
		$(if $(strip $(DEPLOY_PRIORITY_GAS_PRICE)),--priority-gas-price $(DEPLOY_PRIORITY_GAS_PRICE),) \
		$(if $(strip $(VERIFY_API_KEY)),--verify --etherscan-api-key $(VERIFY_API_KEY),) -vvvv

deploy-factory-polygon:
	@$(MAKE) deploy-factory RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-amoy:
	@$(MAKE) deploy-factory RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-bsc:
	@$(MAKE) deploy-factory RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

# Complete deterministic WalletMera stack. Ethereum/Sepolia are canonical; other listed networks are satellites.
deploy-stack:
	@$(FORGE) script $(STACK_SCRIPT) --force --rpc-url $(RPC_URL) --chain $(CHAIN_ID) --broadcast \
		$(if $(strip $(DEPLOY_WITH_GAS_PRICE)),--with-gas-price $(DEPLOY_WITH_GAS_PRICE),) \
		$(if $(strip $(DEPLOY_PRIORITY_GAS_PRICE)),--priority-gas-price $(DEPLOY_PRIORITY_GAS_PRICE),) \
		$(if $(strip $(VERIFY_API_KEY)),--verify --etherscan-api-key $(VERIFY_API_KEY),) -vvvv

deploy-stack-ethereum:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_ETHEREUM)" CHAIN_ID=1 VERIFY_API_KEY="$(ETHERSCAN_API_KEY)"

deploy-stack-polygon:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(ETHERSCAN_API_KEY)"

deploy-stack-bsc:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(ETHERSCAN_API_KEY)"

deploy-stack-base:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_BASE)" CHAIN_ID=8453 VERIFY_API_KEY="$(ETHERSCAN_API_KEY)"

deploy-stack-arbitrum:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_ARBITRUM)" CHAIN_ID=42161 VERIFY_API_KEY="$(ETHERSCAN_API_KEY)"

deploy-stack-amoy:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(ETHERSCAN_API_KEY)"

deploy-stack-sepolia:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_SEPOLIA)" CHAIN_ID=11155111 VERIFY_API_KEY="$(ETHERSCAN_API_KEY)"

deploy-stack-hardhat:
	@$(MAKE) deploy-stack RPC_URL="$(RPC_URL_HARDHAT)" CHAIN_ID=31337

# Point an existing wrapped or unwrapped ENS parent at a deployed WalletMera wildcard resolver.
setup-ens-parent:
	@$(FORGE) script $(ENS_SETUP_SCRIPT) --force --rpc-url $(RPC_URL) --chain $(CHAIN_ID) --broadcast -vvvv

# Recheck/reapply the external ENS resolver and execute a matured WalletMera parent proposal.
execute-ens-parent:
	@$(FORGE) script $(ENS_SETUP_SCRIPT) --sig "runAndExecute()" --force --rpc-url $(RPC_URL) --chain $(CHAIN_ID) --broadcast -vvvv

deploy-meta-proxy-clone-factory:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletMetaProxyCloneFactory.s.sol:DeployMERAWalletMetaProxyCloneFactory

deploy-meta-proxy-clone-factory-polygon:
	@$(MAKE) deploy-meta-proxy-clone-factory RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-meta-proxy-clone-factory-amoy:
	@$(MAKE) deploy-meta-proxy-clone-factory RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-meta-proxy-clone-factory-bsc:
	@$(MAKE) deploy-meta-proxy-clone-factory RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-asset-whitelist-polygon:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletAssetWhiteList.s.sol:DeployMERAWalletAssetWhiteList RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-asset-whitelist-amoy:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletAssetWhiteList.s.sol:DeployMERAWalletAssetWhiteList RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-asset-whitelist-bsc:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletAssetWhiteList.s.sol:DeployMERAWalletAssetWhiteList RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-whitelist-router-polygon:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletWhitelistRouter.s.sol:DeployMERAWalletWhitelistRouter RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-whitelist-router-amoy:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletWhitelistRouter.s.sol:DeployMERAWalletWhitelistRouter RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-whitelist-router-bsc:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletWhitelistRouter.s.sol:DeployMERAWalletWhitelistRouter RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-erc20-approve-checker-polygon:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20ApproveWhitelistChecker.s.sol:DeployMERAWalletERC20ApproveWhitelistChecker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-erc20-approve-checker-amoy:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20ApproveWhitelistChecker.s.sol:DeployMERAWalletERC20ApproveWhitelistChecker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-erc20-approve-checker-bsc:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20ApproveWhitelistChecker.s.sol:DeployMERAWalletERC20ApproveWhitelistChecker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-erc20-transfer-checker-polygon:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20TransferWhitelistChecker.s.sol:DeployMERAWalletERC20TransferWhitelistChecker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-erc20-transfer-checker-amoy:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20TransferWhitelistChecker.s.sol:DeployMERAWalletERC20TransferWhitelistChecker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-erc20-transfer-checker-bsc:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20TransferWhitelistChecker.s.sol:DeployMERAWalletERC20TransferWhitelistChecker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-target-blacklist-checker-polygon:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetBlacklistChecker.s.sol:DeployMERAWalletTargetBlacklistChecker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-target-blacklist-checker-amoy:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetBlacklistChecker.s.sol:DeployMERAWalletTargetBlacklistChecker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-target-blacklist-checker-bsc:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetBlacklistChecker.s.sol:DeployMERAWalletTargetBlacklistChecker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-target-whitelist-checker-polygon:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetWhitelistChecker.s.sol:DeployMERAWalletTargetWhitelistChecker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-target-whitelist-checker-amoy:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetWhitelistChecker.s.sol:DeployMERAWalletTargetWhitelistChecker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-target-whitelist-checker-bsc:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetWhitelistChecker.s.sol:DeployMERAWalletTargetWhitelistChecker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-uniswap-v2-oracle-slippage-checker-polygon:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletUniswapV2OracleSlippageChecker.s.sol:DeployMERAWalletUniswapV2OracleSlippageChecker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-uniswap-v2-oracle-slippage-checker-amoy:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletUniswapV2OracleSlippageChecker.s.sol:DeployMERAWalletUniswapV2OracleSlippageChecker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-uniswap-v2-oracle-slippage-checker-bsc:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletUniswapV2OracleSlippageChecker.s.sol:DeployMERAWalletUniswapV2OracleSlippageChecker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

# On-chain factory contracts (deploy wrapper contracts that expose `deploy(...)` for child contracts).
deploy-factory-asset-whitelist:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletAssetWhiteListFactory.s.sol:DeployMERAWalletAssetWhiteListFactory

deploy-factory-asset-whitelist-polygon:
	@$(MAKE) deploy-factory-asset-whitelist RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-asset-whitelist-amoy:
	@$(MAKE) deploy-factory-asset-whitelist RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-asset-whitelist-bsc:
	@$(MAKE) deploy-factory-asset-whitelist RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-erc20-recipient-whitelist:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20RecipientWhitelistFactory.s.sol:DeployMERAWalletERC20RecipientWhitelistFactory

deploy-factory-erc20-recipient-whitelist-polygon:
	@$(MAKE) deploy-factory-erc20-recipient-whitelist RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-erc20-recipient-whitelist-amoy:
	@$(MAKE) deploy-factory-erc20-recipient-whitelist RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-erc20-recipient-whitelist-bsc:
	@$(MAKE) deploy-factory-erc20-recipient-whitelist RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-whitelist-router:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletWhitelistRouterFactory.s.sol:DeployMERAWalletWhitelistRouterFactory

deploy-factory-whitelist-router-polygon:
	@$(MAKE) deploy-factory-whitelist-router RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-whitelist-router-amoy:
	@$(MAKE) deploy-factory-whitelist-router RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-whitelist-router-bsc:
	@$(MAKE) deploy-factory-whitelist-router RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-erc20-approve-checker:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20ApproveWhitelistCheckerFactory.s.sol:DeployMERAWalletERC20ApproveWhitelistCheckerFactory

deploy-factory-erc20-approve-checker-polygon:
	@$(MAKE) deploy-factory-erc20-approve-checker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-erc20-approve-checker-amoy:
	@$(MAKE) deploy-factory-erc20-approve-checker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-erc20-approve-checker-bsc:
	@$(MAKE) deploy-factory-erc20-approve-checker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-erc20-transfer-checker:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletERC20TransferWhitelistCheckerFactory.s.sol:DeployMERAWalletERC20TransferWhitelistCheckerFactory

deploy-factory-erc20-transfer-checker-polygon:
	@$(MAKE) deploy-factory-erc20-transfer-checker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-erc20-transfer-checker-amoy:
	@$(MAKE) deploy-factory-erc20-transfer-checker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-erc20-transfer-checker-bsc:
	@$(MAKE) deploy-factory-erc20-transfer-checker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-target-blacklist-checker:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetBlacklistCheckerFactory.s.sol:DeployMERAWalletTargetBlacklistCheckerFactory

deploy-factory-target-blacklist-checker-polygon:
	@$(MAKE) deploy-factory-target-blacklist-checker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-target-blacklist-checker-amoy:
	@$(MAKE) deploy-factory-target-blacklist-checker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-target-blacklist-checker-bsc:
	@$(MAKE) deploy-factory-target-blacklist-checker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-target-whitelist-checker:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletTargetWhitelistCheckerFactory.s.sol:DeployMERAWalletTargetWhitelistCheckerFactory

deploy-factory-target-whitelist-checker-polygon:
	@$(MAKE) deploy-factory-target-whitelist-checker RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-target-whitelist-checker-amoy:
	@$(MAKE) deploy-factory-target-whitelist-checker RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-target-whitelist-checker-bsc:
	@$(MAKE) deploy-factory-target-whitelist-checker RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-checker-data-oracle-slippage:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletCheckerDataOracleSlippageCheckerFactory.s.sol:DeployMERAWalletCheckerDataOracleSlippageCheckerFactory

deploy-factory-checker-data-oracle-slippage-polygon:
	@$(MAKE) deploy-factory-checker-data-oracle-slippage RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-checker-data-oracle-slippage-amoy:
	@$(MAKE) deploy-factory-checker-data-oracle-slippage RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-checker-data-oracle-slippage-bsc:
	@$(MAKE) deploy-factory-checker-data-oracle-slippage RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

deploy-factory-uniswap-v2-oracle-slippage:
	@$(MAKE) deploy-factory SCRIPT=script/DeployMERAWalletUniswapV2OracleSlippageCheckerFactory.s.sol:DeployMERAWalletUniswapV2OracleSlippageCheckerFactory

deploy-factory-uniswap-v2-oracle-slippage-polygon:
	@$(MAKE) deploy-factory-uniswap-v2-oracle-slippage RPC_URL="$(RPC_URL_POLYGON)" CHAIN_ID=137 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-uniswap-v2-oracle-slippage-amoy:
	@$(MAKE) deploy-factory-uniswap-v2-oracle-slippage RPC_URL="$(RPC_URL_AMOY)" CHAIN_ID=80002 VERIFY_API_KEY="$(POLYGONSCAN_API_KEY)"

deploy-factory-uniswap-v2-oracle-slippage-bsc:
	@$(MAKE) deploy-factory-uniswap-v2-oracle-slippage RPC_URL="$(RPC_URL_BSC)" CHAIN_ID=56 VERIFY_API_KEY="$(BSCSCAN_API_KEY)"

verify-json-base-wallet:
	@mkdir -p $(OUT_VERIFY_JSON_DIR)
	@CTOR="$(VERIFY_JSON_BASE_WALLET_CTOR)"; \
	if [ -z "$$CTOR" ]; then CTOR=$$(cast abi-encode "c(address,address,address,address,address)" \
		"$(VERIFY_JSON_WALLET_PRIMARY)" "$(VERIFY_JSON_WALLET_BACKUP)" "$(VERIFY_JSON_WALLET_EMERGENCY)" \
		"$(VERIFY_JSON_WALLET_SIGNER)" "$(VERIFY_JSON_WALLET_GUARDIAN)"); fi; \
	$(FORGE) verify-contract $(VERIFY_JSON_BASE_WALLET_ADDR) src/BaseMERAWallet.sol:BaseMERAWallet \
		--chain $(VERIFY_JSON_CHAIN_ID) $(VERIFY_JSON_COMPILE) \
		--constructor-args "$$CTOR" \
		--show-standard-json-input > $(OUT_VERIFY_JSON_DIR)/BaseMERAWallet.chain-$(VERIFY_JSON_CHAIN_ID).standard.json
	@echo Wrote $(OUT_VERIFY_JSON_DIR)/BaseMERAWallet.chain-$(VERIFY_JSON_CHAIN_ID).standard.json
