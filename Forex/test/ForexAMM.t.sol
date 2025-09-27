// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/ForexAMM.sol";
import "../src/ForexVault.sol";
import "../src/SyntheticToken.sol";
import "../src/SyntheticTokenFactory.sol";
import "../src/PythOracle.sol";
import "../src/HedgingModule.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/**
 * @title MockPYUSD
 * @dev Mock PYUSD token for testing
 */
contract MockPYUSD is ERC20 {
    constructor() ERC20("PayPal USD", "PYUSD") {
        _mint(msg.sender, 1000000 * 1e6); // Mint 1M PYUSD
    }
    
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/**
 * @title MockPythOracle
 * @dev Mock Pyth oracle for testing
 */
contract MockPythOracle {
    mapping(string => uint256) public prices;
    uint256 public constant PRICE_PRECISION = 1e8;
    
    constructor() {
        // Set mock prices (USD per unit)
        prices["EUR"] = 108000000; // 1.08 USD per EUR
        prices["JPY"] = 6700000;   // 0.0067 USD per JPY (1 JPY = 0.0067 USD)
        prices["INR"] = 1200000;   // 0.012 USD per INR (1 INR = 0.012 USD)
        prices["XAU"] = 2000000000; // 2000 USD per oz gold
    }
    
    function getPrice(string calldata asset) external view returns (uint256 price, uint256 confidence, uint256 timestamp) {
        price = prices[asset];
        confidence = 1000000; // 0.01% confidence
        timestamp = block.timestamp;
    }
    
    function getExchangeRate(string calldata fromAsset, string calldata toAsset) external view returns (uint256 rate) {
        uint256 fromPrice = prices[fromAsset];
        uint256 toPrice = prices[toAsset];
        rate = (fromPrice * PRICE_PRECISION) / toPrice;
    }
    
    function convertAmount(uint256 amount, string calldata fromAsset, string calldata toAsset) external view returns (uint256 convertedAmount) {
        uint256 rate = this.getExchangeRate(fromAsset, toAsset);
        convertedAmount = (amount * rate) / PRICE_PRECISION;
    }
    
    function hasPriceFeed(string calldata asset) external view returns (bool exists) {
        return prices[asset] > 0;
    }
}

/**
 * @title ForexAMMTest
 * @dev Comprehensive test suite for the Forex AMM system
 */
contract ForexAMMTest is Test {
    // Contracts
    MockPYUSD public pyusd;
    MockPythOracle public oracle;
    ForexVault public vault;
    SyntheticTokenFactory public tokenFactory;
    ForexAMM public amm;
    HedgingModule public hedgingModule;
    
    // Synthetic tokens
    SyntheticToken public sEUR;
    SyntheticToken public sJPY;
    SyntheticToken public sINR;
    SyntheticToken public sXAU;
    
    // Test addresses
    address public alice = address(0x1);
    address public bob = address(0x2);
    address public charlie = address(0x3);
    
    // Test constants
    uint256 public constant INITIAL_PYUSD = 100000 * 1e6; // 100k PYUSD
    uint256 public constant TRADING_AMOUNT = 1000 * 1e6; // 1k PYUSD
    
    function setUp() public {
        // Deploy mock contracts
        pyusd = new MockPYUSD();
        oracle = new MockPythOracle();
        
        // Deploy core contracts
        vault = new ForexVault(address(pyusd));
        tokenFactory = new SyntheticTokenFactory();
        hedgingModule = new HedgingModule(address(vault));
        
        // Deploy AMM
        amm = new ForexAMM(
            address(vault),
            address(tokenFactory),
            address(oracle),
            address(pyusd)
        );
        
        // Set AMM as owner of vault, token factory, and hedging module
        vm.prank(vault.owner());
        vault.transferOwnership(address(amm));
        
        vm.prank(tokenFactory.owner());
        tokenFactory.transferOwnership(address(amm));
        
        vm.prank(hedgingModule.owner());
        hedgingModule.transferOwnership(address(amm));
        
        // Create synthetic tokens
        vm.prank(address(amm));
        sEUR = SyntheticToken(tokenFactory.createToken("EUR", "Synthetic Euro", "sEUR", 6, address(amm)));
        
        vm.prank(address(amm));
        sJPY = SyntheticToken(tokenFactory.createToken("JPY", "Synthetic Japanese Yen", "sJPY", 2, address(amm)));
        
        vm.prank(address(amm));
        sINR = SyntheticToken(tokenFactory.createToken("INR", "Synthetic Indian Rupee", "sINR", 2, address(amm)));
        
        vm.prank(address(amm));
        sXAU = SyntheticToken(tokenFactory.createToken("XAU", "Synthetic Gold", "sXAU", 8, address(amm)));
        
        // Initialize virtual reserves for all tokens (AMM is the owner)
        amm.initializeVirtualReserves(address(sEUR));
        amm.initializeVirtualReserves(address(sJPY));
        amm.initializeVirtualReserves(address(sINR));
        amm.initializeVirtualReserves(address(sXAU));
        
        // Distribute PYUSD to test users
        pyusd.transfer(alice, INITIAL_PYUSD);
        pyusd.transfer(bob, INITIAL_PYUSD);
        pyusd.transfer(charlie, INITIAL_PYUSD);
        
        // Approve PYUSD spending
        vm.prank(alice);
        pyusd.approve(address(vault), type(uint256).max);
        vm.prank(alice);
        pyusd.approve(address(amm), type(uint256).max);
        
        vm.prank(bob);
        pyusd.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        pyusd.approve(address(amm), type(uint256).max);
        
        vm.prank(charlie);
        pyusd.approve(address(vault), type(uint256).max);
        vm.prank(charlie);
        pyusd.approve(address(amm), type(uint256).max);
        
        // Add initial liquidity to vault
        vm.prank(alice);
        vault.deposit(50000 * 1e6); // 50k PYUSD
    }
    
    function testInitialSetup() public {
        // Check initial vault state
        assertEq(vault.totalCollateral(), 50000 * 1e6);
        assertEq(vault.totalSupply(), 50000 * 1e6);
        
        // Check synthetic tokens
        assertEq(sEUR.name(), "Synthetic Euro");
        assertEq(sEUR.symbol(), "sEUR");
        assertEq(sEUR.decimals(), 18); // ERC20 default decimals
        assertEq(sEUR.minter(), address(amm));
        
        // Check virtual reserves
        (uint256 virtualReserve, uint256 virtualUSDReserve) = amm.getVirtualReserves(address(sEUR));
        assertEq(virtualReserve, 1000000 * 1e6); // Virtual reserves initialized
        assertEq(virtualUSDReserve, 1000000 * 1e6);
    }
    
    function testVaultDeposit() public {
        uint256 depositAmount = 10000 * 1e6; // 10k PYUSD
        uint256 initialCollateral = vault.totalCollateral();
        
        vm.prank(alice);
        vault.deposit(depositAmount);
        
        assertEq(vault.totalCollateral(), initialCollateral + depositAmount);
        assertEq(vault.balanceOf(alice), initialCollateral + depositAmount); // Alice has all shares
        // Check that vault has the total amount (initial + new deposit)
        assertEq(pyusd.balanceOf(address(vault)), initialCollateral + depositAmount);
    }
    
    function testVaultWithdraw() public {
        uint256 depositAmount = 10000 * 1e6;
        
        // Deposit first
        vm.prank(alice);
        vault.deposit(depositAmount);
        
        uint256 shares = vault.balanceOf(alice);
        
        // Withdraw
        vm.prank(alice);
        vault.withdraw(shares);
        
        assertEq(vault.totalCollateral(), 0);
        assertEq(vault.balanceOf(alice), 0);
        assertEq(pyusd.balanceOf(alice), INITIAL_PYUSD);
    }
    
    function testSwapPYUSDForToken() public {
        uint256 swapAmount = 1000 * 1e6; // 1k PYUSD
        
        // Get quote first
        (uint256 expectedOut, uint256 fee) = amm.getQuote(address(pyusd), address(sEUR), swapAmount);
        assertTrue(expectedOut > 0);
        assertTrue(fee > 0);
        
        // Perform swap
        vm.prank(alice);
        uint256 actualOut = amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        // Check balances
        assertEq(sEUR.balanceOf(alice), actualOut);
        assertEq(pyusd.balanceOf(alice), 50000 * 1e6 - swapAmount); // Alice had 50k, now has 49k
        assertEq(pyusd.balanceOf(address(vault)), 50000 * 1e6 + fee); // Vault had 50k + fee (3k)
        
        // Check vault state
        assertEq(vault.totalLockedCollateral(), swapAmount - fee); // Amount after fee is locked
    }
    
    function testSwapTokenForPYUSD() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // First, get some sEUR
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        uint256 sEURBalance = sEUR.balanceOf(alice);
        
        // Approve sEUR for AMM
        vm.prank(alice);
        sEUR.approve(address(amm), sEURBalance);
        
        // The vault should have enough collateral from the original deposit
        
        // Perform swap back to PYUSD
        vm.prank(alice);
        uint256 actualOut = amm.swapTokenForPYUSD(address(sEUR), sEURBalance, 0);
        
        // Check balances
        assertEq(sEUR.balanceOf(alice), 0);
        
        // Alice should have: initial - spent + received
        uint256 expectedBalance = 50000 * 1e6 - swapAmount + actualOut;
        assertEq(pyusd.balanceOf(alice), expectedBalance);
        
        // Check vault state
        assertEq(vault.totalLockedCollateral(), 0);
    }
    
    function testCrossAssetSwapDirect() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Get sEUR first
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        uint256 sEURBalance = sEUR.balanceOf(alice);
        
        // Approve sEUR for AMM
        vm.prank(alice);
        sEUR.approve(address(amm), sEURBalance);
        
        // Get quote for cross-asset swap
        (uint256 expectedOut, uint256 fee) = amm.getQuote(address(sEUR), address(sJPY), sEURBalance);
        
        // Perform direct cross-rate swap
        vm.prank(alice);
        uint256 actualOut = amm.swapTokenForToken(address(sEUR), address(sJPY), sEURBalance, 0, true);
        
        // Check balances
        assertEq(sEUR.balanceOf(alice), 0);
        assertEq(sJPY.balanceOf(alice), actualOut);
        assertTrue(actualOut > 0);
    }
    
    function testCrossAssetSwapBurnAndMint() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Get sEUR first
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        uint256 sEURBalance = sEUR.balanceOf(alice);
        
        // Approve sEUR for AMM
        vm.prank(alice);
        sEUR.approve(address(amm), sEURBalance);
        
        // Perform burn and mint swap
        vm.prank(alice);
        uint256 actualOut = amm.swapTokenForToken(address(sEUR), address(sJPY), sEURBalance, 0, false);
        
        // Check balances
        assertEq(sEUR.balanceOf(alice), 0);
        assertEq(sJPY.balanceOf(alice), actualOut);
        assertTrue(actualOut > 0);
    }
    
    function testVirtualReservesUpdate() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Get initial virtual reserves
        (uint256 initialReserve, uint256 initialUSDReserve) = amm.getVirtualReserves(address(sEUR));
        
        // Perform swap
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        // Check virtual reserves updated
        (uint256 newReserve, uint256 newUSDReserve) = amm.getVirtualReserves(address(sEUR));
        assertTrue(newReserve < initialReserve); // Token reserve decreased
        assertTrue(newUSDReserve > initialUSDReserve); // USD reserve increased
    }
    
    function testTradingFees() public {
        uint256 swapAmount = 1000 * 1e6;
        uint256 expectedFee = (swapAmount * 30) / 10000; // 0.3% fee
        uint256 initialVaultBalance = 50000 * 1e6; // Initial vault balance from setup
        
        // Perform swap
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        // Check fee collection - vault should have initial balance + fee
        assertEq(pyusd.balanceOf(address(vault)), initialVaultBalance + expectedFee);
        
        // Check vault metrics
        (uint256 collateral, uint256 lockedCollateral, , uint256 fees, , ) = vault.getVaultMetrics();
        assertEq(fees, expectedFee);
        assertEq(lockedCollateral, swapAmount - expectedFee);
    }
    
    function testMultipleUsersTrading() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Alice swaps PYUSD for sEUR
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        // Bob swaps PYUSD for sJPY
        vm.prank(bob);
        amm.swapPYUSDForToken(address(sJPY), swapAmount, 0);
        
        // Charlie swaps PYUSD for sINR
        vm.prank(charlie);
        amm.swapPYUSDForToken(address(sINR), swapAmount, 0);
        
        // Check balances
        assertTrue(sEUR.balanceOf(alice) > 0);
        assertTrue(sJPY.balanceOf(bob) > 0);
        assertTrue(sINR.balanceOf(charlie) > 0);
        
        // Check vault state
        assertTrue(vault.totalLockedCollateral() > 0);
    }
    
    function testCrossAssetTradingBetweenUsers() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Alice gets sEUR
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        // Bob gets sJPY
        vm.prank(bob);
        amm.swapPYUSDForToken(address(sJPY), swapAmount, 0);
        
        uint256 aliceEUR = sEUR.balanceOf(alice);
        uint256 bobJPY = sJPY.balanceOf(bob);
        
        // Approve tokens for AMM
        vm.prank(alice);
        sEUR.approve(address(amm), aliceEUR);
        vm.prank(bob);
        sJPY.approve(address(amm), bobJPY);
        
        // Alice swaps sEUR for sJPY
        vm.prank(alice);
        amm.swapTokenForToken(address(sEUR), address(sJPY), aliceEUR, 0, true);
        
        // Bob swaps sJPY for sEUR
        vm.prank(bob);
        amm.swapTokenForToken(address(sJPY), address(sEUR), bobJPY, 0, true);
        
        // Check final balances
        assertTrue(sJPY.balanceOf(alice) > 0);
        assertTrue(sEUR.balanceOf(bob) > 0);
    }
    
    function testHedgingModule() public {
        // Test hedging module setup
        assertEq(address(hedgingModule.vault()), address(vault));
        assertEq(hedgingModule.maxHedgeRatio(), 5000); // 50%
        assertEq(hedgingModule.hedgeThreshold(), 1000); // 10%
        
        // Test exposure update
        vm.prank(address(amm));
        hedgingModule.updateExposure("EUR", 1000000); // 1M EUR exposure
        
        (uint256 exposure, uint256 hedged, uint256 hedgeRatio, address hedger) = hedgingModule.getHedgingMetrics("EUR");
        assertEq(exposure, 1000000);
        assertEq(hedged, 0);
        assertEq(hedgeRatio, 0);
        assertEq(hedger, address(0));
        
        // Test hedge execution (would need authorized hedger)
        // This is a stub, so we just test the interface
    }
    
    function testPauseFunctionality() public {
        // Pause AMM
        vm.prank(address(amm.owner()));
        amm.pause();
        
        // Trading should fail when paused
        vm.prank(alice);
        vm.expectRevert();
        amm.swapPYUSDForToken(address(sEUR), 1000 * 1e6, 0);
        
        // Unpause
        vm.prank(address(amm.owner()));
        amm.unpause();
        
        // Trading should work again
        vm.prank(alice);
        amm.swapPYUSDForToken(address(sEUR), 1000 * 1e6, 0);
    }
    
    function testErrorConditions() public {
        // Test zero amount
        vm.prank(alice);
        vm.expectRevert();
        amm.swapPYUSDForToken(address(sEUR), 0, 0);
        
        // Test insufficient balance
        vm.prank(alice);
        vm.expectRevert();
        amm.swapPYUSDForToken(address(sEUR), INITIAL_PYUSD + 1, 0);
        
        // Test invalid token
        vm.prank(alice);
        vm.expectRevert();
        amm.swapPYUSDForToken(address(0), 1000 * 1e6, 0);
        
        // Test same token swap
        vm.prank(alice);
        vm.expectRevert();
        amm.swapTokenForToken(address(sEUR), address(sEUR), 1000 * 1e6, 0, true);
    }
    
    function testQuoteAccuracy() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Get quote
        (uint256 expectedOut, uint256 fee) = amm.getQuote(address(pyusd), address(sEUR), swapAmount);
        
        // Perform actual swap
        vm.prank(alice);
        uint256 actualOut = amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        // Quote should be close to actual (within 1% due to rounding)
        uint256 difference = expectedOut > actualOut ? expectedOut - actualOut : actualOut - expectedOut;
        uint256 tolerance = expectedOut / 100; // 1% tolerance
        assertTrue(difference <= tolerance);
    }
    
    function testVirtualReservesConsistency() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Get initial reserves
        (uint256 initialReserve, uint256 initialUSDReserve) = amm.getVirtualReserves(address(sEUR));
        
        // Perform multiple swaps
        for (uint256 i = 0; i < 5; i++) {
            vm.prank(alice);
            amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
            
            // Check reserves are updated
            (uint256 currentReserve, uint256 currentUSDReserve) = amm.getVirtualReserves(address(sEUR));
            assertTrue(currentReserve < initialReserve);
            assertTrue(currentUSDReserve > initialUSDReserve);
        }
    }
    
    function testNewQuoteFunctions() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Test basic quotePYUSDForToken
        (uint256 amountOut, uint256 fee, uint256 price, uint256 slippageBps) = 
            amm.quotePYUSDForToken(address(sEUR), swapAmount);
        
        console.log("PYUSD -> sEUR Quote:");
        console.log("  Amount Out:", amountOut);
        console.log("  Fee:", fee);
        console.log("  Price:", price);
        console.log("  Slippage (bps):", slippageBps);
        
        assertTrue(amountOut > 0);
        assertTrue(fee > 0);
        assertTrue(price > 0);
        assertTrue(slippageBps >= 0 && slippageBps <= 10000);
        
        // Test basic quoteTokenForPYUSD
        uint256 tokenAmount = 1000 * 1e6; // 1000 sEUR
        (uint256 pyusdOut, uint256 pyusdFee, uint256 pyusdPrice, uint256 pyusdSlippage) = 
            amm.quoteTokenForPYUSD(address(sEUR), tokenAmount);
        
        console.log("sEUR -> PYUSD Quote:");
        console.log("  PYUSD Out:", pyusdOut);
        console.log("  Fee:", pyusdFee);
        console.log("  Price:", pyusdPrice);
        console.log("  Slippage (bps):", pyusdSlippage);
        
        assertTrue(pyusdOut > 0);
        assertTrue(pyusdFee > 0);
        assertTrue(pyusdPrice > 0);
        assertTrue(pyusdSlippage >= 0 && pyusdSlippage <= 10000);
        
        console.log("Basic quote functions test completed successfully!");
    }
    
    function testNewQuoteAccuracy() public {
        uint256 swapAmount = 1000 * 1e6;
        
        // Get quote using new function
        (uint256 expectedOut, uint256 expectedFee, , ) = amm.quotePYUSDForToken(address(sEUR), swapAmount);
        
        // Perform actual swap
        vm.prank(alice);
        uint256 actualOut = amm.swapPYUSDForToken(address(sEUR), swapAmount, 0);
        
        // Quote should be close to actual (within 1% due to rounding)
        uint256 difference = expectedOut > actualOut ? expectedOut - actualOut : actualOut - expectedOut;
        uint256 tolerance = expectedOut / 100; // 1% tolerance
        assertTrue(difference <= tolerance);
        
        console.log("Quote Accuracy Test:");
        console.log("  Expected Out:", expectedOut);
        console.log("  Actual Out:", actualOut);
        console.log("  Difference:", difference);
        console.log("  Tolerance:", tolerance);
    }
}
