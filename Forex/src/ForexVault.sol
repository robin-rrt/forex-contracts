// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title ForexVault
 * @dev PYUSD collateral vault for synthetic forex trading
 * @notice Liquidity providers deposit PYUSD to earn fees from forex trades
 */
contract ForexVault is ERC20, Ownable, ReentrancyGuard, Pausable {
    // PYUSD token
    IERC20 public immutable PYUSD;
    
    // Vault state
    uint256 public totalCollateral; // Total PYUSD in vault
    uint256 public totalFeesCollected; // Total fees earned
    uint256 public totalTradingVolume; // Total trading volume
    uint256 public totalLockedCollateral; // Total locked collateral for synthetic tokens
    
    // Fee configuration
    uint256 public constant TRADING_FEE_BPS = 30; // 0.3% trading fee
    uint256 public constant LP_FEE_BPS = 20; // 0.2% LP fee (from trading fees)
    uint256 public constant BASIS_POINTS = 10000;
    
    // Events
    event Deposit(address indexed user, uint256 pyusdAmount, uint256 sharesMinted);
    event Withdraw(address indexed user, uint256 sharesBurned, uint256 pyusdAmount);
    event TradingFeeCollected(uint256 amount, uint256 lpFee, uint256 protocolFee);
    event CollateralLocked(uint256 amount, string reason);
    event CollateralUnlocked(uint256 amount, string reason);
    
    // Errors
    error InsufficientBalance();
    error InsufficientCollateral();
    error TransferFailed();
    error ZeroAmount();
    error InsufficientAllowance();
    error VaultPaused();
    
    constructor(address _pyusd) ERC20("Forex Vault Shares", "FVS") Ownable(msg.sender) {
        PYUSD = IERC20(_pyusd);
    }
    
    /**
     * @dev Deposit PYUSD to receive vault shares
     * @param amount Amount of PYUSD to deposit
     */
    function deposit(uint256 amount) external nonReentrant whenNotPaused {
        if (amount == 0) revert ZeroAmount();
        if (PYUSD.balanceOf(msg.sender) < amount) revert InsufficientBalance();
        if (PYUSD.allowance(msg.sender, address(this)) < amount) revert InsufficientAllowance();
        
        // Calculate shares to mint
        uint256 shares = totalSupply() == 0 ? amount : (amount * totalSupply()) / totalCollateral;
        
        // Transfer PYUSD from user
        if (!PYUSD.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        
        // Update state
        totalCollateral += amount;
        
        // Mint shares to user
        _mint(msg.sender, shares);
        
        emit Deposit(msg.sender, amount, shares);
    }
    
    /**
     * @dev Withdraw PYUSD by burning vault shares
     * @param shares Amount of shares to burn
     */
    function withdraw(uint256 shares) external nonReentrant whenNotPaused {
        if (shares == 0) revert ZeroAmount();
        if (balanceOf(msg.sender) < shares) revert InsufficientBalance();
        
        // Calculate PYUSD to withdraw
        uint256 pyusdAmount = (shares * totalCollateral) / totalSupply();
        
        // Update state
        totalCollateral -= pyusdAmount;
        
        // Burn shares
        _burn(msg.sender, shares);
        
        // Transfer PYUSD to user
        if (!PYUSD.transfer(msg.sender, pyusdAmount)) revert TransferFailed();
        
        emit Withdraw(msg.sender, shares, pyusdAmount);
    }
    
    /**
     * @dev Lock collateral for trading (called by AMM)
     * @param amount Amount of PYUSD to lock
     * @param reason Reason for locking (e.g., "EUR_MINT", "JPY_MINT")
     */
    function lockCollateral(uint256 amount, string calldata reason) external onlyOwner {
        if (amount > totalCollateral) revert InsufficientCollateral();
        totalLockedCollateral += amount;
        emit CollateralLocked(amount, reason);
    }
    
    /**
     * @dev Unlock collateral after trading (called by AMM)
     * @param amount Amount of PYUSD to unlock
     * @param reason Reason for unlocking (e.g., "EUR_BURN", "JPY_BURN")
     */
    function unlockCollateral(uint256 amount, string calldata reason) external onlyOwner {
        // Allow unlocking more than locked if there's enough total collateral
        if (amount > totalCollateral) revert InsufficientCollateral();
        
        // Reduce locked collateral, but don't go below zero
        if (amount > totalLockedCollateral) {
            totalLockedCollateral = 0;
        } else {
            totalLockedCollateral -= amount;
        }
        
        // Approve AMM to spend PYUSD if needed
        if (PYUSD.allowance(address(this), msg.sender) < amount) {
            PYUSD.approve(msg.sender, amount);
        }
        
        emit CollateralUnlocked(amount, reason);
    }
    
    /**
     * @dev Collect trading fees
     * @param totalFee Total trading fee collected
     */
    function collectTradingFee(uint256 totalFee) external onlyOwner {
        uint256 lpFee = (totalFee * LP_FEE_BPS) / BASIS_POINTS;
        uint256 protocolFee = totalFee - lpFee;
        
        // Add LP fee to total collateral (increases share value)
        totalCollateral += lpFee;
        totalFeesCollected += totalFee;
        
        emit TradingFeeCollected(totalFee, lpFee, protocolFee);
    }
    
    /**
     * @dev Update trading volume
     * @param volume Additional trading volume
     */
    function updateTradingVolume(uint256 volume) external onlyOwner {
        totalTradingVolume += volume;
    }
    
    /**
     * @dev Get vault utilization ratio
     * @return utilization Utilization ratio in basis points
     */
    function getUtilizationRatio() external view returns (uint256 utilization) {
        if (totalCollateral == 0) return 0;
        return (totalLockedCollateral * BASIS_POINTS) / totalCollateral;
    }
    
    /**
     * @dev Get user's share value in PYUSD
     * @param user User address
     * @return value User's share value in PYUSD
     */
    function getUserShareValue(address user) external view returns (uint256 value) {
        if (totalSupply() == 0) return 0;
        return (balanceOf(user) * totalCollateral) / totalSupply();
    }
    
    /**
     * @dev Get vault metrics
     * @return collateral Total collateral in vault
     * @return lockedCollateral Total locked collateral
     * @return shares Total shares outstanding
     * @return fees Total fees collected
     * @return volume Total trading volume
     * @return utilization Utilization ratio in basis points
     */
    function getVaultMetrics() external view returns (
        uint256 collateral,
        uint256 lockedCollateral,
        uint256 shares,
        uint256 fees,
        uint256 volume,
        uint256 utilization
    ) {
        return (
            totalCollateral,
            totalLockedCollateral,
            totalSupply(),
            totalFeesCollected,
            totalTradingVolume,
            this.getUtilizationRatio()
        );
    }
    
    /**
     * @dev Emergency pause function
     */
    function pause() external onlyOwner {
        _pause();
    }
    
    /**
     * @dev Unpause function
     */
    function unpause() external onlyOwner {
        _unpause();
    }
    
    /**
     * @dev Emergency withdraw function (only when paused)
     * @param amount Amount of PYUSD to withdraw
     */
    function emergencyWithdraw(uint256 amount) external onlyOwner whenPaused {
        if (amount > totalCollateral) revert InsufficientCollateral();
        totalCollateral -= amount;
        if (!PYUSD.transfer(owner(), amount)) revert TransferFailed();
    }
}

