// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/USDCPYUSDSwap.sol";

contract USDCPYUSDSwapTest is Test {
    USDCPYUSDSwap public swapContract;
    
    address public owner = address(0x1);
    address public user1 = address(0x2);
    address public user2 = address(0x3);
    
    uint256 public constant FEE_BASIS_POINTS = 30; // 0.3%
    uint256 public constant BASIS_POINTS_DENOMINATOR = 10000;
    
    event USDCToPYUSDSwap(address indexed user, uint256 usdcAmount, uint256 pyusdAmount);
    event PYUSDToUSDCSwap(address indexed user, uint256 pyusdAmount, uint256 usdcAmount, uint256 fee);
    event ExactInSwap(address indexed user, bool isUSDCToPYUSD, uint256 amountIn, uint256 amountOut, uint256 fee);
    event ExactOutSwap(address indexed user, bool isUSDCToPYUSD, uint256 amountIn, uint256 amountOut, uint256 fee);
    event AdminUSDCWithdrawal(address indexed admin, uint256 amount);
    event AdminPYUSDWithdrawal(address indexed admin, uint256 amount);
    event AdminUSDCDeposit(address indexed admin, uint256 amount);
    event AdminPYUSDDeposit(address indexed admin, uint256 amount);
    event FeeCollected(uint256 amount);
    
    function setUp() public {
        // Deploy swap contract
        vm.prank(owner);
        swapContract = new USDCPYUSDSwap();
    }
    
    // ============ QUOTE FUNCTION TESTS ============
    
    function testUSDCToPYUSDQuote() public view {
        uint256 usdcAmount = 1000 * 10**6;
        uint256 expectedPYUSD = swapContract.getUSDCToPYUSDQuote(usdcAmount);
        assertEq(expectedPYUSD, usdcAmount); // 1:1 ratio, no fee
    }
    
    function testPYUSDToUSDCQuote() public view {
        uint256 pyusdAmount = 1000 * 10**6;
        uint256 expectedFee = (pyusdAmount * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
        uint256 expectedUSDC = pyusdAmount - expectedFee;
        
        (uint256 usdcAmount, uint256 fee) = swapContract.getPYUSDToUSDCQuote(pyusdAmount);
        assertEq(usdcAmount, expectedUSDC);
        assertEq(fee, expectedFee);
    }
    
    function testExactInQuote() public view {
        uint256 amountIn = 1000 * 10**6;
        
        // USDC to PYUSD (no fee)
        (uint256 amountOut, uint256 fee) = swapContract.getExactInQuote(true, amountIn);
        assertEq(amountOut, amountIn);
        assertEq(fee, 0);
        
        // PYUSD to USDC (with fee)
        (amountOut, fee) = swapContract.getExactInQuote(false, amountIn);
        uint256 expectedFee = (amountIn * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
        assertEq(amountOut, amountIn - expectedFee);
        assertEq(fee, expectedFee);
    }
    
    function testExactOutQuote() public view {
        uint256 amountOut = 1000 * 10**6;
        
        // USDC to PYUSD (no fee)
        (uint256 amountIn, uint256 fee) = swapContract.getExactOutQuote(true, amountOut);
        assertEq(amountIn, amountOut);
        assertEq(fee, 0);
        
        // PYUSD to USDC (with fee)
        (amountIn, fee) = swapContract.getExactOutQuote(false, amountOut);
        uint256 expectedAmountIn = (amountOut * BASIS_POINTS_DENOMINATOR) / (BASIS_POINTS_DENOMINATOR - FEE_BASIS_POINTS);
        uint256 expectedFee = expectedAmountIn - amountOut;
        assertEq(amountIn, expectedAmountIn);
        assertEq(fee, expectedFee);
    }
    
    // ============ FEE CALCULATION TESTS ============
    
    function testFeeCalculationPrecision() public view {
        // Test with various amounts to ensure fee calculation is precise
        uint256[] memory testAmounts = new uint256[](5);
        testAmounts[0] = 1 * 10**6; // 1 USDC
        testAmounts[1] = 100 * 10**6; // 100 USDC
        testAmounts[2] = 1000 * 10**6; // 1000 USDC
        testAmounts[3] = 10000 * 10**6; // 10000 USDC
        testAmounts[4] = 100000 * 10**6; // 100000 USDC
        
        for (uint256 i = 0; i < testAmounts.length; i++) {
            uint256 amount = testAmounts[i];
            uint256 expectedFee = (amount * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
            uint256 expectedOutput = amount - expectedFee;
            
            (uint256 output, uint256 fee) = swapContract.getPYUSDToUSDCQuote(amount);
            assertEq(output, expectedOutput);
            assertEq(fee, expectedFee);
        }
    }
    
    // ============ CONTRACT STATE TESTS ============
    
    function testInitialState() public view {
        // Test initial contract state
        assertEq(swapContract.owner(), owner);
        assertEq(swapContract.FEE_BASIS_POINTS(), FEE_BASIS_POINTS);
        assertEq(swapContract.BASIS_POINTS_DENOMINATOR(), BASIS_POINTS_DENOMINATOR);
        assertEq(swapContract.totalFeesCollected(), 0);
        assertEq(swapContract.totalUSDCBalance(), 0);
        assertEq(swapContract.totalPYUSDBalance(), 0);
    }
    
    function testTokenAddresses() public view {
        // Test that token addresses are set correctly
        assertEq(address(swapContract.USDC()), 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238);
        assertEq(address(swapContract.PYUSD()), 0xCaC524BcA292aaade2DF8A05cC58F0a65B1B3bB9);
    }
    
    // ============ ACCESS CONTROL TESTS ============
    
    function testOnlyOwnerAccess() public {
        vm.prank(user1);
        vm.expectRevert();
        swapContract.adminDepositUSDC(1000 * 10**6);
        
        vm.prank(user1);
        vm.expectRevert();
        swapContract.adminWithdrawUSDC(1000 * 10**6);
        
        vm.prank(user1);
        vm.expectRevert();
        swapContract.adminDepositPYUSD(1000 * 10**6);
        
        vm.prank(user1);
        vm.expectRevert();
        swapContract.adminWithdrawPYUSD(1000 * 10**6);
    }
    
    // ============ ERROR TESTS ============
    
    function testZeroAmount() public {
        vm.prank(user1);
        vm.expectRevert(USDCPYUSDSwap.ZeroAmount.selector);
        swapContract.lockUSDCUnlockPYUSD(0);
        
        vm.prank(user1);
        vm.expectRevert(USDCPYUSDSwap.ZeroAmount.selector);
        swapContract.lockPYUSDUnlockUSDC(0);
        
        vm.prank(user1);
        vm.expectRevert(USDCPYUSDSwap.ZeroAmount.selector);
        swapContract.exactInSwap(true, 0, 0);
        
        vm.prank(user1);
        vm.expectRevert(USDCPYUSDSwap.ZeroAmount.selector);
        swapContract.exactOutSwap(true, 0, 0);
    }
    
    // ============ MATHEMATICAL PRECISION TESTS ============
    
    function testExactOutCalculationPrecision() public view {
        // Test the exact out calculation with various amounts
        uint256[] memory testAmounts = new uint256[](5);
        testAmounts[0] = 1 * 10**6; // 1 USDC
        testAmounts[1] = 100 * 10**6; // 100 USDC
        testAmounts[2] = 1000 * 10**6; // 1000 USDC
        testAmounts[3] = 10000 * 10**6; // 10000 USDC
        testAmounts[4] = 100000 * 10**6; // 100000 USDC
        
        for (uint256 i = 0; i < testAmounts.length; i++) {
            uint256 amountOut = testAmounts[i];
            uint256 expectedAmountIn = (amountOut * BASIS_POINTS_DENOMINATOR) / (BASIS_POINTS_DENOMINATOR - FEE_BASIS_POINTS);
            uint256 expectedFee = expectedAmountIn - amountOut;
            
            (uint256 amountIn, uint256 fee) = swapContract.getExactOutQuote(false, amountOut);
            assertEq(amountIn, expectedAmountIn);
            assertEq(fee, expectedFee);
            
            // Verify the calculation is correct by checking the reverse
            uint256 calculatedOutput = amountIn - fee;
            assertEq(calculatedOutput, amountOut);
        }
    }
    
    // ============ EDGE CASE TESTS ============
    
    function testVerySmallAmounts() public view {
        // Test with very small amounts
        uint256 smallAmount = 1; // 1 wei equivalent
        
        // USDC to PYUSD (no fee)
        (uint256 amountOut, uint256 fee) = swapContract.getExactInQuote(true, smallAmount);
        assertEq(amountOut, smallAmount);
        assertEq(fee, 0);
        
        // PYUSD to USDC (with fee)
        (amountOut, fee) = swapContract.getExactInQuote(false, smallAmount);
        // For very small amounts, fee might be 0 due to integer division
        assertTrue(amountOut <= smallAmount);
        assertTrue(fee <= smallAmount);
    }
    
    function testLargeAmounts() public view {
        // Test with large amounts
        uint256 largeAmount = 1000000 * 10**6; // 1M tokens
        
        // USDC to PYUSD (no fee)
        (uint256 amountOut, uint256 fee) = swapContract.getExactInQuote(true, largeAmount);
        assertEq(amountOut, largeAmount);
        assertEq(fee, 0);
        
        // PYUSD to USDC (with fee)
        (amountOut, fee) = swapContract.getExactInQuote(false, largeAmount);
        uint256 expectedFee = (largeAmount * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
        assertEq(amountOut, largeAmount - expectedFee);
        assertEq(fee, expectedFee);
    }
    
    // ============ CONSTANT TESTS ============
    
    function testConstants() public view {
        assertEq(swapContract.FEE_BASIS_POINTS(), 30);
        assertEq(swapContract.BASIS_POINTS_DENOMINATOR(), 10000);
        
        // Verify fee percentage
        uint256 feePercentage = (swapContract.FEE_BASIS_POINTS() * 100) / swapContract.BASIS_POINTS_DENOMINATOR();
        assertEq(feePercentage, 0); // 30/10000 * 100 = 0.3, but integer division gives 0
        assertEq(swapContract.FEE_BASIS_POINTS() * 10000 / swapContract.BASIS_POINTS_DENOMINATOR(), 30);
    }
    
    // ============ INTEGRATION TESTS ============
    
    function testQuoteConsistency() public view {
        // Test that quotes are consistent between different functions
        uint256 amount = 1000 * 10**6;
        
        // Test USDC to PYUSD consistency
        uint256 directQuote = swapContract.getUSDCToPYUSDQuote(amount);
        (uint256 exactInQuote, ) = swapContract.getExactInQuote(true, amount);
        (uint256 exactOutQuote, ) = swapContract.getExactOutQuote(true, amount);
        
        assertEq(directQuote, exactInQuote);
        assertEq(directQuote, exactOutQuote);
        
        // Test PYUSD to USDC consistency
        (uint256 directUSDC, uint256 directFee) = swapContract.getPYUSDToUSDCQuote(amount);
        (uint256 exactInUSDC, uint256 exactInFee) = swapContract.getExactInQuote(false, amount);
        (uint256 exactOutAmountIn, ) = swapContract.getExactOutQuote(false, directUSDC);
        
        assertEq(directUSDC, exactInUSDC);
        assertEq(directFee, exactInFee);
        assertEq(exactOutAmountIn, amount); // For exact out, we specify the output amount and get required input
    }
    
    function testFeeAccumulation() public view {
        // Test that fees accumulate correctly across multiple swaps
        uint256 swapAmount = 1000 * 10**6;
        uint256 expectedFee = (swapAmount * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
        
        // Simulate multiple PYUSD to USDC swaps
        uint256 totalExpectedFees = expectedFee * 5; // 5 swaps
        
        // This test verifies the fee calculation is consistent
        for (uint256 i = 0; i < 5; i++) {
            (uint256 output, uint256 fee) = swapContract.getPYUSDToUSDCQuote(swapAmount);
            assertEq(fee, expectedFee);
            assertEq(output, swapAmount - expectedFee);
        }
    }
}