// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/ForexVault.sol";
import "../src/SyntheticTokenFactory.sol";
import "../src/PythOracle.sol";
import "../src/ForexAMM.sol";
import "../src/HedgingModule.sol";

/**
 * @title DeployForexSystem
 * @dev Deployment script for the complete Forex AMM system
 * @notice Deploys all contracts and sets up the system for production use
 */
contract DeployForexSystem is Script {
    // Contract addresses (will be set during deployment)
    ForexVault public vault;
    SyntheticTokenFactory public tokenFactory;
    PythOracle public oracle;
    ForexAMM public amm;
    HedgingModule public hedgingModule;
    
    // Synthetic tokens
    SyntheticToken public sEUR;
    SyntheticToken public sJPY;
    SyntheticToken public sINR;
    SyntheticToken public sXAU;
    
    // Configuration
    address public constant PYUSD_SEPOLIA = 0xCaC524BcA292aaade2DF8A05cC58F0a65B1B3bB9;
    address public constant PYTH_SEPOLIA = 0x2880aB155794e7179c9eE2e38200202908C17B43;
    
    // Pyth price feed IDs (Sepolia testnet) - These need to be updated with actual IDs
    bytes32 public constant EUR_USD_FEED_ID = 0xa995d00bb36a63cef7fd2c287dc105fc8f3d93779f062f09551b0af3e81ec30b;
    bytes32 public constant JPY_USD_FEED_ID = 0xef2c98c804ba503c6a707e38be4dfbb16683775f195b091252bf24693042fd52;
    bytes32 public constant INR_USD_FEED_ID = 0x0ac0f9a2886fc2dd708bc66cc2cea359052ce89d324f45d95fadbc6c4fcf1809;
    bytes32 public constant XAU_USD_FEED_ID = 0x765d2ba906dbc32ca17cc11f5310a89e9ee1f6420508c63861f2f8ba4ee34bb2;


    
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        
        console.log("Deploying Forex AMM System...");
        console.log("Deployer address:", deployer);
        console.log("Deployer balance:", deployer.balance / 1e18, "ETH");
        
        vm.startBroadcast(deployerPrivateKey);
        
        // Step 1: Deploy core contracts
        console.log("\n=== Deploying Core Contracts ===");
        
        vault = new ForexVault(PYUSD_SEPOLIA);
        console.log("ForexVault deployed at:", address(vault));
        
        tokenFactory = new SyntheticTokenFactory();
        console.log("SyntheticTokenFactory deployed at:", address(tokenFactory));
        
        oracle = new PythOracle();
        console.log("PythOracle deployed at:", address(oracle));
        
        hedgingModule = new HedgingModule(address(vault));
        console.log("HedgingModule deployed at:", address(hedgingModule));
        
        // Step 2: Deploy AMM
        console.log("\n=== Deploying AMM ===");
        
        amm = new ForexAMM(
            address(vault),
            address(tokenFactory),
            address(oracle),
            PYUSD_SEPOLIA
        );
        console.log("ForexAMM deployed at:", address(amm));
        
        // Step 3: Create synthetic tokens (before transferring ownership)
        console.log("\n=== Creating Synthetic Tokens ===");
        
        sEUR = SyntheticToken(tokenFactory.createToken(
            "EUR",
            "Synthetic Euro",
            "sEUR",
            6,
            address(amm)
        ));
        console.log("sEUR deployed at:", address(sEUR));
        
        sJPY = SyntheticToken(tokenFactory.createToken(
            "JPY",
            "Synthetic Japanese Yen",
            "sJPY",
            2,
            address(amm)
        ));
        console.log("sJPY deployed at:", address(sJPY));
        
        sINR = SyntheticToken(tokenFactory.createToken(
            "INR",
            "Synthetic Indian Rupee",
            "sINR",
            2,
            address(amm)
        ));
        console.log("sINR deployed at:", address(sINR));
        
        sXAU = SyntheticToken(tokenFactory.createToken(
            "XAU",
            "Synthetic Gold",
            "sXAU",
            8,
            address(amm)
        ));
        console.log("sXAU deployed at:", address(sXAU));
        
        // Step 4: Transfer ownership to AMM
        console.log("\n=== Setting Up Ownership ===");
        
        vault.transferOwnership(address(amm));
        console.log("Vault ownership transferred to AMM");
        
        tokenFactory.transferOwnership(address(amm));
        console.log("TokenFactory ownership transferred to AMM");
        
        // Step 5: Configure Oracle with price feeds
        console.log("\n=== Configuring Oracle ===");
        
        oracle.addPriceFeed("EUR", EUR_USD_FEED_ID);
        oracle.addPriceFeed("JPY", JPY_USD_FEED_ID);
        oracle.addPriceFeed("INR", INR_USD_FEED_ID);
        oracle.addPriceFeed("XAU", XAU_USD_FEED_ID);
        console.log("Price feeds configured");
        
        // Initialize virtual reserves for all tokens
        console.log("\n=== Initializing Virtual Reserves ===");
        amm.initializeVirtualReserves(address(sEUR));
        amm.initializeVirtualReserves(address(sJPY));
        amm.initializeVirtualReserves(address(sINR));
        amm.initializeVirtualReserves(address(sXAU));
        console.log("Virtual reserves initialized for all tokens");
        
        // Step 6: Configure AMM settings
        console.log("\n=== Configuring AMM ===");
        
        amm.setDirectCrossRateEnabled(true);
        console.log("Direct cross-rate trading enabled");
        
        // Step 7: Configure Hedging Module
        console.log("\n=== Configuring Hedging Module ===");
        
        hedgingModule.setHedgeThreshold(1000); // 10%
        hedgingModule.setMaxHedgeRatio(5000); // 50%
        console.log("Hedging module configured");
        
        vm.stopBroadcast();
        
        // Step 8: Verify deployment
        console.log("\n=== Deployment Verification ===");
        _verifyDeployment();
        
        // Step 9: Save deployment info
        _saveDeploymentInfo();
        
        console.log("\n=== Deployment Complete ===");
        console.log("All contracts deployed successfully!");
    }
    
    function _verifyDeployment() internal view {
        // Verify vault
        assert(address(vault) != address(0));
        assert(vault.owner() == address(amm));
        
        // Verify token factory
        assert(address(tokenFactory) != address(0));
        assert(tokenFactory.owner() == address(amm));
        
        // Verify oracle
        assert(address(oracle) != address(0));
        assert(oracle.hasPriceFeed("EUR"));
        assert(oracle.hasPriceFeed("JPY"));
        assert(oracle.hasPriceFeed("INR"));
        assert(oracle.hasPriceFeed("XAU"));
        
        // Verify AMM
        assert(address(amm) != address(0));
        assert(address(amm.vault()) == address(vault));
        assert(address(amm.tokenFactory()) == address(tokenFactory));
        assert(address(amm.oracle()) == address(oracle));
        
        // Verify synthetic tokens
        assert(address(sEUR) != address(0));
        assert(address(sJPY) != address(0));
        assert(address(sINR) != address(0));
        assert(address(sXAU) != address(0));
        
        // Verify token factory registry
        assert(tokenFactory.getTokenAddress("EUR") == address(sEUR));
        assert(tokenFactory.getTokenAddress("JPY") == address(sJPY));
        assert(tokenFactory.getTokenAddress("INR") == address(sINR));
        assert(tokenFactory.getTokenAddress("XAU") == address(sXAU));
        
        console.log("All contracts verified successfully");
    }
    
    function _saveDeploymentInfo() internal {
        string memory deploymentInfo = string(abi.encodePacked(
            "Forex AMM System Deployment Info\n",
            "================================\n\n",
            "Core Contracts:\n",
            "  ForexVault: ", vm.toString(address(vault)), "\n",
            "  SyntheticTokenFactory: ", vm.toString(address(tokenFactory)), "\n",
            "  PythOracle: ", vm.toString(address(oracle)), "\n",
            "  ForexAMM: ", vm.toString(address(amm)), "\n",
            "  HedgingModule: ", vm.toString(address(hedgingModule)), "\n\n",
            "Synthetic Tokens:\n",
            "  sEUR: ", vm.toString(address(sEUR)), "\n",
            "  sJPY: ", vm.toString(address(sJPY)), "\n",
            "  sINR: ", vm.toString(address(sINR)), "\n",
            "  sXAU: ", vm.toString(address(sXAU)), "\n\n",
            "Configuration:\n",
            "  PYUSD Token: ", vm.toString(PYUSD_SEPOLIA), "\n",
            "  Pyth Oracle: ", vm.toString(PYTH_SEPOLIA), "\n",
            "  Trading Fee: 0.3%\n",
            "  LP Fee: 0.2%\n",
            "  Direct Cross-Rate: Enabled\n\n",
            "Next Steps:\n",
            "1. Update Pyth price feed IDs with actual Sepolia testnet IDs\n",
            "2. Fund the oracle with ETH for price updates\n",
            "3. Add liquidity to the vault by depositing PYUSD\n",
            "4. Test the system with small amounts\n",
            "5. Set up monitoring and alerting\n"
        ));
        
        console.log("Deployment completed successfully!");
        console.log("Deployment info:");
        console.log(deploymentInfo);
    }
    
    /**
     * @dev Function to update price feeds after deployment
     * @param asset Asset symbol
     * @param priceFeedId Actual Pyth price feed ID
     */
    function updatePriceFeed(string calldata asset, bytes32 priceFeedId) external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(deployerPrivateKey);
        
        oracle.addPriceFeed(asset, priceFeedId);
        console.log("Updated price feed for", asset, "to", vm.toString(priceFeedId));
        
        vm.stopBroadcast();
    }
    
    /**
     * @dev Function to add initial liquidity
     * @param amount Amount of PYUSD to deposit
     */
    function addInitialLiquidity(uint256 amount) external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // Approve PYUSD spending
        IERC20(PYUSD_SEPOLIA).approve(address(vault), amount);
        
        // Deposit to vault
        vault.deposit(amount);
        
        console.log("Added", amount / 1e6, "PYUSD to vault");
        console.log("Vault shares:", vault.balanceOf(deployer));
        
        vm.stopBroadcast();
    }
    
    /**
     * @dev Function to test the system with a small swap
     */
    function testSystem() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        
        vm.startBroadcast(deployerPrivateKey);
        
        uint256 testAmount = 100 * 1e6; // 100 PYUSD
        
        // Approve PYUSD for AMM
        IERC20(PYUSD_SEPOLIA).approve(address(amm), testAmount);
        
        // Test swap PYUSD -> sEUR
        uint256 sEUROut = amm.swapPYUSDForToken(address(sEUR), testAmount, 0);
        
        console.log("Test swap completed:");
        console.log("  PYUSD in:", testAmount / 1e6);
        console.log("  sEUR out:", sEUROut / 1e6);
        console.log("  sEUR balance:", sEUR.balanceOf(deployer) / 1e6);
        
        vm.stopBroadcast();
    }
}
