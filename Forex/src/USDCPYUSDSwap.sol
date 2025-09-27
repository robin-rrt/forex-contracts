// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title USDC/PYUSD Swap Contract
 * @dev Allows 1:1 swapping between USDC and PYUSD with admin controls
 */
contract USDCPYUSDSwap is Ownable, ReentrancyGuard {
    // Token addresses on Sepolia
    IERC20 public constant USDC = IERC20(0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238);
    IERC20 public constant PYUSD = IERC20(0xCaC524BcA292aaade2DF8A05cC58F0a65B1B3bB9);
    
    // User deposit tracking
    mapping(address => uint256) public userUSDCDeposits;
    mapping(address => uint256) public userPYUSDDeposits;
    
    // Contract balances
    uint256 public totalUSDCBalance;
    uint256 public totalPYUSDBalance;
    
    // Fee configuration
    uint256 public constant FEE_BASIS_POINTS = 30; // 0.3% = 30 basis points
    uint256 public constant BASIS_POINTS_DENOMINATOR = 10000;
    
    // Fee tracking
    uint256 public totalFeesCollected;
    
    // Events
    event USDCToPYUSDSwap(address indexed user, uint256 usdcAmount, uint256 pyusdAmount);
    event PYUSDToUSDCSwap(address indexed user, uint256 pyusdAmount, uint256 usdcAmount, uint256 fee);
    event ExactInSwap(address indexed user, bool isUSDCToPYUSD, uint256 amountIn, uint256 amountOut, uint256 fee);
    event ExactOutSwap(address indexed user, bool isUSDCToPYUSD, uint256 amountIn, uint256 amountOut, uint256 fee);
    event USDCDeposited(address indexed user, uint256 amount);
    event PYUSDDeposited(address indexed user, uint256 amount);
    event USDCWithdrawn(address indexed user, uint256 amount);
    event PYUSDWithdrawn(address indexed user, uint256 amount);
    event AdminUSDCWithdrawal(address indexed admin, uint256 amount);
    event AdminPYUSDWithdrawal(address indexed admin, uint256 amount);
    event AdminUSDCDeposit(address indexed admin, uint256 amount);
    event AdminPYUSDDeposit(address indexed admin, uint256 amount);
    event FeeCollected(uint256 amount);
    
    // Errors
    error InsufficientBalance();
    error InsufficientContractBalance();
    error TransferFailed();
    error ZeroAmount();
    error InsufficientAllowance();
    error InvalidSwapType();
    error InsufficientOutputAmount();
    error ExcessiveInputAmount();
    
    constructor() Ownable(msg.sender) {}
    
    /**
     * @dev Lock USDC and unlock PYUSD in 1:1 ratio
     * @param amount Amount of USDC to lock
     */
    function lockUSDCUnlockPYUSD(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (USDC.balanceOf(msg.sender) < amount) revert InsufficientBalance();
        if (USDC.allowance(msg.sender, address(this)) < amount) revert InsufficientAllowance();
        if (PYUSD.balanceOf(address(this)) < amount) revert InsufficientContractBalance();
        
        // Transfer USDC from user to contract
        if (!USDC.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        
        // Transfer PYUSD from contract to user
        if (!PYUSD.transfer(msg.sender, amount)) revert TransferFailed();
        
        // Update tracking
        userUSDCDeposits[msg.sender] += amount;
        totalUSDCBalance += amount;
        totalPYUSDBalance -= amount;
        
        emit USDCToPYUSDSwap(msg.sender, amount, amount);
    }
    
    /**
     * @dev Lock PYUSD and unlock USDC with 0.3% fee
     * @param amount Amount of PYUSD to lock
     */
    function lockPYUSDUnlockUSDC(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (PYUSD.balanceOf(msg.sender) < amount) revert InsufficientBalance();
        if (PYUSD.allowance(msg.sender, address(this)) < amount) revert InsufficientAllowance();
        
        // Calculate fee (0.3% of PYUSD amount)
        uint256 fee = (amount * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
        uint256 usdcAmount = amount - fee;
        
        if (USDC.balanceOf(address(this)) < usdcAmount) revert InsufficientContractBalance();
        
        // Transfer PYUSD from user to contract
        if (!PYUSD.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        
        // Transfer USDC from contract to user (amount minus fee)
        if (!USDC.transfer(msg.sender, usdcAmount)) revert TransferFailed();
        
        // Update tracking
        userPYUSDDeposits[msg.sender] += amount;
        totalPYUSDBalance += amount;
        totalUSDCBalance -= usdcAmount;
        totalFeesCollected += fee;
        
        emit PYUSDToUSDCSwap(msg.sender, amount, usdcAmount, fee);
        emit FeeCollected(fee);
    }
    
    /**
     * @dev Get PYUSD balance of the contract
     * @return Balance of PYUSD in the contract
     */
    function getPYUSDBalance() external view returns (uint256) {
        return PYUSD.balanceOf(address(this));
    }
    
    /**
     * @dev Get USDC balance of the contract
     * @return Balance of USDC in the contract
     */
    function getUSDCBalance() external view returns (uint256) {
        return USDC.balanceOf(address(this));
    }
    
    /**
     * @dev Get user's total USDC deposits
     * @param user Address of the user
     * @return Total USDC deposited by the user
     */
    function getUserUSDCDeposits(address user) external view returns (uint256) {
        return userUSDCDeposits[user];
    }
    
    /**
     * @dev Get user's total PYUSD deposits
     * @param user Address of the user
     * @return Total PYUSD deposited by the user
     */
    function getUserPYUSDDeposits(address user) external view returns (uint256) {
        return userPYUSDDeposits[user];
    }
    
    /**
     * @dev Get total fees collected by the contract
     * @return Total fees collected
     */
    function getTotalFeesCollected() external view returns (uint256) {
        return totalFeesCollected;
    }
    
    // ============ QUOTE FUNCTIONS ============
    
    /**
     * @dev Get quote for USDC to PYUSD swap (no fee)
     * @param usdcAmount Amount of USDC to swap
     * @return pyusdAmount Amount of PYUSD user will receive
     */
    function getUSDCToPYUSDQuote(uint256 usdcAmount) external pure returns (uint256 pyusdAmount) {
        return usdcAmount; // 1:1 ratio, no fee
    }
    
    /**
     * @dev Get quote for PYUSD to USDC swap (with 0.3% fee)
     * @param pyusdAmount Amount of PYUSD to swap
     * @return usdcAmount Amount of USDC user will receive
     * @return fee Amount of fee deducted
     */
    function getPYUSDToUSDCQuote(uint256 pyusdAmount) external pure returns (uint256 usdcAmount, uint256 fee) {
        fee = (pyusdAmount * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
        usdcAmount = pyusdAmount - fee;
    }
    
    /**
     * @dev Get quote for exact input swap
     * @param isUSDCToPYUSD True if swapping USDC to PYUSD, false for PYUSD to USDC
     * @param amountIn Amount of input token
     * @return amountOut Amount of output token user will receive
     * @return fee Amount of fee (0 for USDC to PYUSD, calculated for PYUSD to USDC)
     */
    function getExactInQuote(bool isUSDCToPYUSD, uint256 amountIn) external pure returns (uint256 amountOut, uint256 fee) {
        if (isUSDCToPYUSD) {
            // USDC to PYUSD: 1:1 ratio, no fee
            amountOut = amountIn;
            fee = 0;
        } else {
            // PYUSD to USDC: 1:1 ratio with 0.3% fee
            fee = (amountIn * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
            amountOut = amountIn - fee;
        }
    }
    
    /**
     * @dev Get quote for exact output swap
     * @param isUSDCToPYUSD True if swapping USDC to PYUSD, false for PYUSD to USDC
     * @param amountOut Desired amount of output token
     * @return amountIn Amount of input token required
     * @return fee Amount of fee (0 for USDC to PYUSD, calculated for PYUSD to USDC)
     */
    function getExactOutQuote(bool isUSDCToPYUSD, uint256 amountOut) external pure returns (uint256 amountIn, uint256 fee) {
        if (isUSDCToPYUSD) {
            // USDC to PYUSD: 1:1 ratio, no fee
            amountIn = amountOut;
            fee = 0;
        } else {
            // PYUSD to USDC: 1:1 ratio with 0.3% fee
            // amountOut = amountIn - fee
            // amountOut = amountIn - (amountIn * 30 / 10000)
            // amountOut = amountIn * (1 - 30/10000)
            // amountOut = amountIn * (9970/10000)
            // amountIn = amountOut * (10000/9970)
            amountIn = (amountOut * BASIS_POINTS_DENOMINATOR) / (BASIS_POINTS_DENOMINATOR - FEE_BASIS_POINTS);
            fee = amountIn - amountOut;
        }
    }
    
    // ============ EXACT IN/OUT SWAP FUNCTIONS ============
    
    /**
     * @dev Execute exact input swap
     * @param isUSDCToPYUSD True if swapping USDC to PYUSD, false for PYUSD to USDC
     * @param amountIn Amount of input token to swap
     * @param minAmountOut Minimum amount of output token expected (slippage protection)
     */
    function exactInSwap(bool isUSDCToPYUSD, uint256 amountIn, uint256 minAmountOut) external nonReentrant {
        if (amountIn == 0) revert ZeroAmount();
        
        uint256 amountOut;
        uint256 fee;
        
        if (isUSDCToPYUSD) {
            // USDC to PYUSD: 1:1 ratio, no fee
            if (USDC.balanceOf(msg.sender) < amountIn) revert InsufficientBalance();
            if (USDC.allowance(msg.sender, address(this)) < amountIn) revert InsufficientAllowance();
            if (PYUSD.balanceOf(address(this)) < amountIn) revert InsufficientContractBalance();
            
            amountOut = amountIn;
            fee = 0;
            
            if (amountOut < minAmountOut) revert InsufficientOutputAmount();
            
            // Transfer USDC from user to contract
            if (!USDC.transferFrom(msg.sender, address(this), amountIn)) revert TransferFailed();
            
            // Transfer PYUSD from contract to user
            if (!PYUSD.transfer(msg.sender, amountOut)) revert TransferFailed();
            
            // Update tracking
            userUSDCDeposits[msg.sender] += amountIn;
            totalUSDCBalance += amountIn;
            totalPYUSDBalance -= amountOut;
            
        } else {
            // PYUSD to USDC: 1:1 ratio with 0.3% fee
            if (PYUSD.balanceOf(msg.sender) < amountIn) revert InsufficientBalance();
            if (PYUSD.allowance(msg.sender, address(this)) < amountIn) revert InsufficientAllowance();
            
            fee = (amountIn * FEE_BASIS_POINTS) / BASIS_POINTS_DENOMINATOR;
            amountOut = amountIn - fee;
            
            if (USDC.balanceOf(address(this)) < amountOut) revert InsufficientContractBalance();
            if (amountOut < minAmountOut) revert InsufficientOutputAmount();
            
            // Transfer PYUSD from user to contract
            if (!PYUSD.transferFrom(msg.sender, address(this), amountIn)) revert TransferFailed();
            
            // Transfer USDC from contract to user (amount minus fee)
            if (!USDC.transfer(msg.sender, amountOut)) revert TransferFailed();
            
            // Update tracking
            userPYUSDDeposits[msg.sender] += amountIn;
            totalPYUSDBalance += amountIn;
            totalUSDCBalance -= amountOut;
            totalFeesCollected += fee;
        }
        
        emit ExactInSwap(msg.sender, isUSDCToPYUSD, amountIn, amountOut, fee);
        if (fee > 0) emit FeeCollected(fee);
    }
    
    /**
     * @dev Execute exact output swap
     * @param isUSDCToPYUSD True if swapping USDC to PYUSD, false for PYUSD to USDC
     * @param amountOut Desired amount of output token
     * @param maxAmountIn Maximum amount of input token willing to pay (slippage protection)
     */
    function exactOutSwap(bool isUSDCToPYUSD, uint256 amountOut, uint256 maxAmountIn) external nonReentrant {
        if (amountOut == 0) revert ZeroAmount();
        
        uint256 amountIn;
        uint256 fee;
        
        if (isUSDCToPYUSD) {
            // USDC to PYUSD: 1:1 ratio, no fee
            amountIn = amountOut;
            fee = 0;
            
            if (USDC.balanceOf(msg.sender) < amountIn) revert InsufficientBalance();
            if (USDC.allowance(msg.sender, address(this)) < amountIn) revert InsufficientAllowance();
            if (PYUSD.balanceOf(address(this)) < amountOut) revert InsufficientContractBalance();
            if (amountIn > maxAmountIn) revert ExcessiveInputAmount();
            
            // Transfer USDC from user to contract
            if (!USDC.transferFrom(msg.sender, address(this), amountIn)) revert TransferFailed();
            
            // Transfer PYUSD from contract to user
            if (!PYUSD.transfer(msg.sender, amountOut)) revert TransferFailed();
            
            // Update tracking
            userUSDCDeposits[msg.sender] += amountIn;
            totalUSDCBalance += amountIn;
            totalPYUSDBalance -= amountOut;
            
        } else {
            // PYUSD to USDC: 1:1 ratio with 0.3% fee
            amountIn = (amountOut * BASIS_POINTS_DENOMINATOR) / (BASIS_POINTS_DENOMINATOR - FEE_BASIS_POINTS);
            fee = amountIn - amountOut;
            
            if (PYUSD.balanceOf(msg.sender) < amountIn) revert InsufficientBalance();
            if (PYUSD.allowance(msg.sender, address(this)) < amountIn) revert InsufficientAllowance();
            if (USDC.balanceOf(address(this)) < amountOut) revert InsufficientContractBalance();
            if (amountIn > maxAmountIn) revert ExcessiveInputAmount();
            
            // Transfer PYUSD from user to contract
            if (!PYUSD.transferFrom(msg.sender, address(this), amountIn)) revert TransferFailed();
            
            // Transfer USDC from contract to user
            if (!USDC.transfer(msg.sender, amountOut)) revert TransferFailed();
            
            // Update tracking
            userPYUSDDeposits[msg.sender] += amountIn;
            totalPYUSDBalance += amountIn;
            totalUSDCBalance -= amountOut;
            totalFeesCollected += fee;
        }
        
        emit ExactOutSwap(msg.sender, isUSDCToPYUSD, amountIn, amountOut, fee);
        if (fee > 0) emit FeeCollected(fee);
    }
    
    // ============ ADMIN FUNCTIONS ============
    
    /**
     * @dev Admin function to withdraw all PYUSD from the contract
     */
    function adminWithdrawAllPYUSD() external onlyOwner {
        uint256 balance = PYUSD.balanceOf(address(this));
        if (balance == 0) revert InsufficientContractBalance();
        
        if (!PYUSD.transfer(owner(), balance)) revert TransferFailed();
        
        totalPYUSDBalance = 0;
        
        emit AdminPYUSDWithdrawal(owner(), balance);
    }
    
    /**
     * @dev Admin function to withdraw all USDC from the contract
     */
    function adminWithdrawAllUSDC() external onlyOwner {
        uint256 balance = USDC.balanceOf(address(this));
        if (balance == 0) revert InsufficientContractBalance();
        
        if (!USDC.transfer(owner(), balance)) revert TransferFailed();
        
        totalUSDCBalance = 0;
        
        emit AdminUSDCWithdrawal(owner(), balance);
    }
    
    /**
     * @dev Admin function to deposit PYUSD into the contract
     * @param amount Amount of PYUSD to deposit
     */
    function adminDepositPYUSD(uint256 amount) external onlyOwner {
        if (amount == 0) revert ZeroAmount();
        if (PYUSD.balanceOf(msg.sender) < amount) revert InsufficientBalance();
        if (PYUSD.allowance(msg.sender, address(this)) < amount) revert InsufficientAllowance();
        
        if (!PYUSD.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        
        totalPYUSDBalance += amount;
        
        emit AdminPYUSDDeposit(owner(), amount);
    }
    
    /**
     * @dev Admin function to deposit USDC into the contract
     * @param amount Amount of USDC to deposit
     */
    function adminDepositUSDC(uint256 amount) external onlyOwner {
        if (amount == 0) revert ZeroAmount();
        if (USDC.balanceOf(msg.sender) < amount) revert InsufficientBalance();
        if (USDC.allowance(msg.sender, address(this)) < amount) revert InsufficientAllowance();
        
        if (!USDC.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        
        totalUSDCBalance += amount;
        
        emit AdminUSDCDeposit(owner(), amount);
    }
    
    /**
     * @dev Admin function to withdraw specific amount of PYUSD
     * @param amount Amount of PYUSD to withdraw
     */
    function adminWithdrawPYUSD(uint256 amount) external onlyOwner {
        if (amount == 0) revert ZeroAmount();
        if (PYUSD.balanceOf(address(this)) < amount) revert InsufficientContractBalance();
        
        if (!PYUSD.transfer(owner(), amount)) revert TransferFailed();
        
        totalPYUSDBalance -= amount;
        
        emit AdminPYUSDWithdrawal(owner(), amount);
    }
    
    /**
     * @dev Admin function to withdraw specific amount of USDC
     * @param amount Amount of USDC to withdraw
     */
    function adminWithdrawUSDC(uint256 amount) external onlyOwner {
        if (amount == 0) revert ZeroAmount();
        if (USDC.balanceOf(address(this)) < amount) revert InsufficientContractBalance();
        
        if (!USDC.transfer(owner(), amount)) revert TransferFailed();
        
        totalUSDCBalance -= amount;
        
        emit AdminUSDCWithdrawal(owner(), amount);
    }
}
