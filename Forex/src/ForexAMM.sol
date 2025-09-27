// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "./ForexVault.sol";
import "./SyntheticToken.sol";
import "./SyntheticTokenFactory.sol";
import "./PythOracle.sol";

/**
 * @title ForexAMM
 * @dev AMM for synthetic forex trading with virtual reserves and oracle pricing
 * @notice Implements cross-asset trading with both burn/mint and direct cross-rate methods
 */
contract ForexAMM is Ownable, ReentrancyGuard, Pausable {
    // Core contracts
    ForexVault public immutable vault;
    SyntheticTokenFactory public immutable tokenFactory;
    PythOracle public immutable oracle;
    IERC20 public immutable PYUSD;
    
    // Virtual reserves for each synthetic asset
    mapping(address => uint256) public virtualReserves; // token => virtual reserve amount
    mapping(address => uint256) public virtualUSDReserves; // token => virtual USD reserve amount
    
    
    // Trading configuration
    uint256 public constant TRADING_FEE_BPS = 30; // 0.3% trading fee
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant VIRTUAL_RESERVE_BASE = 1000000 * 1e6; // 1M PYUSD base virtual reserves
    
    // Cross-asset trading configuration
    bool public allowDirectCrossRate = true; // Allow direct cross-rate swaps
    bool public preferDirectCrossRate = true; // Prefer direct cross-rate for non-USD pairs
    
    // Events
    event Swap(
        address indexed user,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut,
        uint256 fee,
        bool isDirectCrossRate
    );
    event VirtualReservesUpdated(address indexed token, uint256 virtualReserve, uint256 virtualUSDReserve);
    event TradingFeeCollected(uint256 amount);
    event CrossRateTradingToggled(bool enabled);
    
    // Structs
    struct MarketData {
        address token;
        string asset;
        uint256 oraclePrice;
        uint256 confidence;
        uint256 expo;
        uint256 ammPrice;
        uint256 priceDeviationBps;
        uint256 virtualReserve;
        uint256 virtualUSDReserve;
        uint256 totalCollateral;
        uint256 lockedCollateral;
        uint256 utilization;
    }
    
    // Errors
    error InvalidToken();
    error InsufficientBalance();
    error InsufficientAllowance();
    error InsufficientLiquidity();
    error InvalidAmount();
    error TransferFailed();
    error OraclePriceError();
    error CrossRateDisabled();
    error SameToken();
    error ZeroAmount();
    error TokenNotInitialized();
    error InsufficientFee();
    
    constructor(
        address _vault,
        address _tokenFactory,
        address _oracle,
        address _pyusd
    ) Ownable(msg.sender) {
        vault = ForexVault(_vault);
        tokenFactory = SyntheticTokenFactory(_tokenFactory);
        oracle = PythOracle(_oracle);
        PYUSD = IERC20(_pyusd);
        
        // Virtual reserves will be initialized when tokens are created
    }
    
    /**
     * @dev Initialize virtual reserves for a specific token
     * @param token Token address to initialize
     */
    function initializeVirtualReserves(address token) external onlyOwner {
        if (virtualReserves[token] == 0) {
            virtualReserves[token] = VIRTUAL_RESERVE_BASE;
            virtualUSDReserves[token] = VIRTUAL_RESERVE_BASE;
            emit VirtualReservesUpdated(token, VIRTUAL_RESERVE_BASE, VIRTUAL_RESERVE_BASE);
        }
    }
    
    /**
     * @dev Swap PYUSD for synthetic token (mint) with price update
     * @param tokenOut Synthetic token to receive
     * @param amountIn Amount of PYUSD to swap
     * @param minAmountOut Minimum amount of synthetic token expected
     * @param priceUpdate Pyth price update data (empty array to skip update)
     */
    function swapPYUSDForToken(
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        bytes[] calldata priceUpdate
    ) external payable nonReentrant whenNotPaused returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (tokenOut == address(0)) revert InvalidToken();
        if (PYUSD.balanceOf(msg.sender) < amountIn) revert InsufficientBalance();
        if (PYUSD.allowance(msg.sender, address(this)) < amountIn) revert InsufficientAllowance();
        
        // Update prices if price update data is provided
        if (priceUpdate.length > 0) {
            // Get the required fee for the price update
            uint256 updateFee = oracle.getUpdateFee(priceUpdate);
            
            // Check if enough ETH was sent for the price update
            if (msg.value < updateFee) revert InsufficientFee();
            
            // Update prices using Pyth
            oracle.updatePrices{value: updateFee}(priceUpdate);
            
            // Refund any excess ETH
            if (msg.value > updateFee) {
                payable(msg.sender).transfer(msg.value - updateFee);
            }
        }
        
        // Get oracle price for the synthetic token (now fresh if updated)
        string memory asset = tokenFactory.getAssetSymbol(tokenOut);
        (uint256 price, , ) = oracle.getPrice(asset);
        
        // Calculate amount out using virtual AMM
        amountOut = _calculateSwapOut(
            amountIn,
            virtualUSDReserves[tokenOut],
            virtualReserves[tokenOut],
            price
        );
        
        if (amountOut < minAmountOut) revert InsufficientLiquidity();
        
        // Calculate trading fee
        uint256 fee = (amountIn * TRADING_FEE_BPS) / BASIS_POINTS;
        uint256 amountInAfterFee = amountIn - fee;
        
        // Transfer PYUSD from user
        if (!PYUSD.transferFrom(msg.sender, address(this), amountIn)) revert TransferFailed();
        
        // Lock collateral in vault (amount after fee)
        vault.lockCollateral(amountInAfterFee, string(abi.encodePacked("MINT_", asset)));
        
        // Mint synthetic token to user
        SyntheticToken(tokenOut).mint(msg.sender, amountOut);
        
        // Update virtual reserves
        _updateVirtualReserves(tokenOut, amountInAfterFee, amountOut, true);
        
        // Collect trading fee
        _collectTradingFee(fee);
        
        emit Swap(msg.sender, address(PYUSD), tokenOut, amountIn, amountOut, fee, false);
        
        return amountOut;
    }
    
    /**
     * @dev Swap PYUSD for synthetic token (mint) - backward compatible version without price update
     * @param tokenOut Synthetic token to receive
     * @param amountIn Amount of PYUSD to swap
     * @param minAmountOut Minimum amount of synthetic token expected
     * @return amountOut Amount of synthetic token received
     */
    function swapPYUSDForToken(
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut
    ) external nonReentrant whenNotPaused returns (uint256 amountOut) {
        // Call the main function with empty price update array
        bytes[] memory emptyPriceUpdate = new bytes[](0);
        return this.swapPYUSDForToken(tokenOut, amountIn, minAmountOut, emptyPriceUpdate);
    }
    
    /**
     * @dev Swap synthetic token for PYUSD (burn)
     * @param tokenIn Synthetic token to swap
     * @param amountIn Amount of synthetic token to swap
     * @param minAmountOut Minimum amount of PYUSD expected
     */
    function swapTokenForPYUSD(
        address tokenIn,
        uint256 amountIn,
        uint256 minAmountOut
    ) external nonReentrant whenNotPaused returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (tokenIn == address(0)) revert InvalidToken();
        if (IERC20(tokenIn).balanceOf(msg.sender) < amountIn) revert InsufficientBalance();
        if (IERC20(tokenIn).allowance(msg.sender, address(this)) < amountIn) revert InsufficientAllowance();
        
        // Use internal function with keepInAMM = false (transfer to user)
        return _swapTokenForPYUSDInternal(tokenIn, amountIn, minAmountOut, false);
    }
    
    /**
     * @dev Cross-asset swap (synthetic to synthetic)
     * @param tokenIn Input synthetic token
     * @param tokenOut Output synthetic token
     * @param amountIn Amount of input token
     * @param minAmountOut Minimum amount of output token expected
     * @param useDirectCrossRate Whether to use direct cross-rate or burn/mint method
     */
    function swapTokenForToken(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        bool useDirectCrossRate
    ) external nonReentrant whenNotPaused returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (tokenIn == address(0) || tokenOut == address(0)) revert InvalidToken();
        if (tokenIn == tokenOut) revert SameToken();
        if (IERC20(tokenIn).balanceOf(msg.sender) < amountIn) revert InsufficientBalance();
        if (IERC20(tokenIn).allowance(msg.sender, address(this)) < amountIn) revert InsufficientAllowance();
        
        // Check if direct cross-rate is allowed and preferred
        bool shouldUseDirect = useDirectCrossRate && allowDirectCrossRate;
        if (useDirectCrossRate && !allowDirectCrossRate) revert CrossRateDisabled();
        
        if (shouldUseDirect) {
            amountOut = _directCrossRateSwap(tokenIn, tokenOut, amountIn, minAmountOut);
        } else {
            amountOut = _burnAndMintSwap(tokenIn, tokenOut, amountIn, minAmountOut);
        }
        
        return amountOut;
    }
    
    // ============ QUOTE FUNCTIONS ============
    
    /**
     * @dev Quote the amount of synthetic token received for a given PYUSD amount
     * @param tokenOut Address of the synthetic token to receive
     * @param amountIn Amount of PYUSD to swap
     * @return amountOut Amount of synthetic token to receive
     * @return fee Trading fee in PYUSD
     * @return price Current oracle price of the synthetic token
     * @return slippageBps Slippage in basis points
     */
    function quotePYUSDForToken(
        address tokenOut,
        uint256 amountIn
    ) external view returns (
        uint256 amountOut,
        uint256 fee,
        uint256 price,
        uint256 slippageBps
    ) {
        if (amountIn == 0) return (0, 0, 0, 0);
        if (tokenOut == address(0)) revert InvalidToken();
        if (virtualReserves[tokenOut] == 0) revert TokenNotInitialized();
        
        string memory asset = tokenFactory.getAssetSymbol(tokenOut);
        (uint256 oraclePrice, , ) = oracle.getPrice(asset);
        
        // Calculate amount out using virtual reserves
        uint256 amountOutBeforeFee = _calculateSwapOut(
            amountIn,
            virtualUSDReserves[tokenOut],
            virtualReserves[tokenOut],
            oraclePrice
        );
        
        fee = (amountIn * TRADING_FEE_BPS) / BASIS_POINTS;
        amountOut = amountOutBeforeFee;
        
        // Calculate slippage (difference between oracle price and AMM price)
        uint256 expectedAmount = (amountIn * 1e18) / oraclePrice;
        if (expectedAmount > 0 && amountOut > 0) {
            if (expectedAmount > amountOut) {
                slippageBps = ((expectedAmount - amountOut) * BASIS_POINTS) / expectedAmount;
            } else {
                slippageBps = ((amountOut - expectedAmount) * BASIS_POINTS) / expectedAmount;
            }
        }
        
        return (amountOut, fee, oraclePrice, slippageBps);
    }
    
    /**
     * @dev Quote the amount of PYUSD received for a given synthetic token amount
     * @param tokenIn Address of the synthetic token to swap
     * @param amountIn Amount of synthetic token to swap
     * @return amountOut Amount of PYUSD to receive
     * @return fee Trading fee in PYUSD
     * @return price Current oracle price of the synthetic token
     * @return slippageBps Slippage in basis points
     */
    function quoteTokenForPYUSD(
        address tokenIn,
        uint256 amountIn
    ) external view returns (
        uint256 amountOut,
        uint256 fee,
        uint256 price,
        uint256 slippageBps
    ) {
        if (amountIn == 0) return (0, 0, 0, 0);
        if (tokenIn == address(0)) revert InvalidToken();
        if (virtualReserves[tokenIn] == 0) revert TokenNotInitialized();
        
        string memory asset = tokenFactory.getAssetSymbol(tokenIn);
        (uint256 oraclePrice, , ) = oracle.getPrice(asset);
        
        // Calculate amount out using virtual reserves
        uint256 amountOutBeforeFee = _calculateSwapOut(
            amountIn,
            virtualReserves[tokenIn],
            virtualUSDReserves[tokenIn],
            oraclePrice
        );
        
        fee = (amountOutBeforeFee * TRADING_FEE_BPS) / BASIS_POINTS;
        amountOut = amountOutBeforeFee - fee;
        
        // Calculate slippage (difference between oracle price and AMM price)
        uint256 expectedAmount = (amountIn * oraclePrice) / 1e18;
        if (expectedAmount > 0 && amountOutBeforeFee > 0) {
            if (expectedAmount > amountOutBeforeFee) {
                slippageBps = ((expectedAmount - amountOutBeforeFee) * BASIS_POINTS) / expectedAmount;
            } else {
                slippageBps = ((amountOutBeforeFee - expectedAmount) * BASIS_POINTS) / expectedAmount;
            }
        }
        
        return (amountOut, fee, oraclePrice, slippageBps);
    }
    
    /**
     * @dev Quote cross-asset swap (synthetic token to synthetic token)
     * @param tokenIn Address of the input synthetic token
     * @param tokenOut Address of the output synthetic token
     * @param amountIn Amount of input token
     * @param useDirectCrossRate Whether to use direct cross-rate calculation
     * @return amountOut Amount of output token to receive
     * @return fee Total trading fee in PYUSD equivalent
     * @return crossRate Cross-rate between the two assets
     * @return slippageBps Slippage in basis points
     */
    function quoteTokenForToken(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        bool useDirectCrossRate
    ) external view returns (
        uint256 amountOut,
        uint256 fee,
        uint256 crossRate,
        uint256 slippageBps
    ) {
        if (amountIn == 0) return (0, 0, 0, 0);
        if (tokenIn == address(0) || tokenOut == address(0)) revert InvalidToken();
        if (tokenIn == tokenOut) revert SameToken();
        if (virtualReserves[tokenIn] == 0 || virtualReserves[tokenOut] == 0) revert TokenNotInitialized();
        
        string memory assetIn = tokenFactory.getAssetSymbol(tokenIn);
        string memory assetOut = tokenFactory.getAssetSymbol(tokenOut);
        
        (uint256 priceIn, , ) = oracle.getPrice(assetIn);
        (uint256 priceOut, , ) = oracle.getPrice(assetOut);
        
        if (useDirectCrossRate && allowDirectCrossRate) {
            // Direct cross-rate calculation
            crossRate = (priceOut * 1e18) / priceIn;
            
            // Calculate amount out using cross-rate
            uint256 amountOutBeforeFee = (amountIn * crossRate) / 1e18;
            
            // Apply AMM spread (simulate virtual reserves impact)
            uint256 spreadBps = _calculateAMMSpread(tokenIn, tokenOut, amountIn);
            amountOut = amountOutBeforeFee - (amountOutBeforeFee * spreadBps) / BASIS_POINTS;
            
            // Calculate fee in PYUSD equivalent
            uint256 pyusdEquivalent = (amountIn * priceIn) / 1e18;
            fee = (pyusdEquivalent * TRADING_FEE_BPS) / BASIS_POINTS;
            
            // Calculate slippage
            if (amountOutBeforeFee > 0) {
                slippageBps = ((amountOutBeforeFee - amountOut) * BASIS_POINTS) / amountOutBeforeFee;
            }
        } else {
            // Burn and mint method (two-step process)
            // Step 1: Token -> PYUSD
            (uint256 pyusdAmount, uint256 fee1, , ) = this.quoteTokenForPYUSD(tokenIn, amountIn);
            
            // Step 2: PYUSD -> Token
            (uint256 finalAmount, uint256 fee2, , ) = this.quotePYUSDForToken(tokenOut, pyusdAmount);
            
            amountOut = finalAmount;
            fee = fee1 + fee2;
            crossRate = (priceOut * 1e18) / priceIn;
            
            // Calculate slippage for burn/mint method
            uint256 expectedAmount = (amountIn * crossRate) / 1e18;
            if (expectedAmount > 0) {
                slippageBps = ((expectedAmount - amountOut) * BASIS_POINTS) / expectedAmount;
            }
        }
        
        return (amountOut, fee, crossRate, slippageBps);
    }
    
    /**
     * @dev Get current market price for a synthetic token
     * @param token Address of the synthetic token
     * @return oraclePrice Current oracle price
     * @return ammPrice Current AMM price (with virtual reserves)
     * @return priceDeviationBps Price deviation from oracle in basis points
     */
    function getTokenPrice(address token) external view returns (
        uint256 oraclePrice,
        uint256 ammPrice,
        uint256 priceDeviationBps
    ) {
        if (token == address(0)) revert InvalidToken();
        if (virtualReserves[token] == 0) revert TokenNotInitialized();
        
        string memory asset = tokenFactory.getAssetSymbol(token);
        (oraclePrice, , ) = oracle.getPrice(asset);
        
        // Calculate AMM price from virtual reserves
        if (virtualReserves[token] > 0 && virtualUSDReserves[token] > 0) {
            ammPrice = (virtualUSDReserves[token] * 1e18) / virtualReserves[token];
        }
        
        // Calculate price deviation
        if (oraclePrice > 0 && ammPrice > 0) {
            if (ammPrice > oraclePrice) {
                priceDeviationBps = ((ammPrice - oraclePrice) * BASIS_POINTS) / oraclePrice;
            } else {
                priceDeviationBps = ((oraclePrice - ammPrice) * BASIS_POINTS) / oraclePrice;
            }
        }
        
        return (oraclePrice, ammPrice, priceDeviationBps);
    }
    
    /**
     * @dev Get comprehensive market data for a token
     * @param token Address of the synthetic token
     * @return marketData Struct containing all market information
     */
    function getMarketData(address token) external view returns (MarketData memory marketData) {
        if (token == address(0)) revert InvalidToken();
        if (virtualReserves[token] == 0) revert TokenNotInitialized();
        
        string memory asset = tokenFactory.getAssetSymbol(token);
        (uint256 oraclePrice, uint256 confidence, uint256 expo) = oracle.getPrice(asset);
        
        marketData.token = token;
        marketData.asset = asset;
        marketData.oraclePrice = oraclePrice;
        marketData.confidence = confidence;
        marketData.expo = expo;
        marketData.virtualReserve = virtualReserves[token];
        marketData.virtualUSDReserve = virtualUSDReserves[token];
        
        // Calculate AMM price
        if (virtualReserves[token] > 0 && virtualUSDReserves[token] > 0) {
            marketData.ammPrice = (virtualUSDReserves[token] * 1e18) / virtualReserves[token];
        }
        
        // Calculate price deviation
        if (oraclePrice > 0 && marketData.ammPrice > 0) {
            if (marketData.ammPrice > oraclePrice) {
                marketData.priceDeviationBps = ((marketData.ammPrice - oraclePrice) * BASIS_POINTS) / oraclePrice;
            } else {
                marketData.priceDeviationBps = ((oraclePrice - marketData.ammPrice) * BASIS_POINTS) / oraclePrice;
            }
        }
        
        // Get vault metrics
        (marketData.totalCollateral, marketData.lockedCollateral, , , , marketData.utilization) = vault.getVaultMetrics();
        
        return marketData;
    }
    
    /**
     * @dev Direct cross-rate swap using oracle cross rates
     */
    function _directCrossRateSwap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut
    ) internal returns (uint256 amountOut) {
        string memory assetIn = tokenFactory.getAssetSymbol(tokenIn);
        string memory assetOut = tokenFactory.getAssetSymbol(tokenOut);
        
        // Get cross rate from oracle
        uint256 crossRate = oracle.getExchangeRate(assetIn, assetOut);
        
        // Calculate amount out
        amountOut = (amountIn * crossRate) / oracle.PRICE_PRECISION();
        
        // Apply trading fee
        uint256 fee = (amountOut * TRADING_FEE_BPS) / BASIS_POINTS;
        amountOut = amountOut - fee;
        
        if (amountOut < minAmountOut) revert InsufficientLiquidity();
        
        // Burn input token
        SyntheticToken(tokenIn).burn(msg.sender, amountIn);
        
        // Mint output token
        SyntheticToken(tokenOut).mint(msg.sender, amountOut);
        
        // Update virtual reserves for both tokens
        _updateVirtualReservesCrossRate(tokenIn, tokenOut, amountIn, amountOut);
        
        // Collect trading fee
        _collectTradingFee(fee);
        
        emit Swap(msg.sender, tokenIn, tokenOut, amountIn, amountOut, fee, true);
        
        return amountOut;
    }
    
    /**
     * @dev Burn and mint swap via USD hub
     */
    function _burnAndMintSwap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut
    ) internal returns (uint256 amountOut) {
        // First swap: tokenIn -> PYUSD (internal call, keep PYUSD in AMM)
        uint256 pyusdAmount = _swapTokenForPYUSDInternal(tokenIn, amountIn, 0, true);
        
        // Second swap: PYUSD -> tokenOut (internal call)
        amountOut = _swapPYUSDForTokenInternal(tokenOut, pyusdAmount, minAmountOut);
        
        return amountOut;
    }
    
    /**
     * @dev Internal version of swapPYUSDForToken (no reentrancy guard)
     */
    function _swapPYUSDForTokenInternal(
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut
    ) internal returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (tokenOut == address(0)) revert InvalidToken();
        
        // Get oracle price for the synthetic token
        string memory asset = tokenFactory.getAssetSymbol(tokenOut);
        (uint256 price, , ) = oracle.getPrice(asset);
        
        // Calculate amount out using virtual AMM
        amountOut = _calculateSwapOut(
            amountIn,
            virtualUSDReserves[tokenOut],
            virtualReserves[tokenOut],
            price
        );
        
        if (amountOut < minAmountOut) revert InsufficientLiquidity();
        
        // Calculate trading fee
        uint256 fee = (amountIn * TRADING_FEE_BPS) / BASIS_POINTS;
        uint256 amountInAfterFee = amountIn - fee;
        
        // Lock collateral in vault (amount after fee)
        vault.lockCollateral(amountInAfterFee, string(abi.encodePacked("MINT_", asset)));
        
        // Mint synthetic token to user
        SyntheticToken(tokenOut).mint(msg.sender, amountOut);
        
        // Update virtual reserves
        _updateVirtualReserves(tokenOut, amountInAfterFee, amountOut, true);
        
        // Collect trading fee
        _collectTradingFee(fee);
        
        emit Swap(msg.sender, address(PYUSD), tokenOut, amountIn, amountOut, fee, false);
        
        return amountOut;
    }
    
    /**
     * @dev Internal version of swapTokenForPYUSD (no reentrancy guard)
     * @param keepInAMM If true, keeps PYUSD in AMM instead of transferring to user
     */
    function _swapTokenForPYUSDInternal(
        address tokenIn,
        uint256 amountIn,
        uint256 minAmountOut,
        bool keepInAMM
    ) internal returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (tokenIn == address(0)) revert InvalidToken();
        
        // Get oracle price for the synthetic token
        string memory asset = tokenFactory.getAssetSymbol(tokenIn);
        (uint256 price, , ) = oracle.getPrice(asset);
        
        // Calculate amount out using virtual AMM
        amountOut = _calculateSwapOut(
            amountIn,
            virtualReserves[tokenIn],
            virtualUSDReserves[tokenIn],
            price
        );
        
        if (amountOut < minAmountOut) revert InsufficientLiquidity();
        
        // Calculate trading fee
        uint256 fee = (amountOut * TRADING_FEE_BPS) / BASIS_POINTS;
        uint256 amountOutAfterFee = amountOut - fee;
        
        // Burn synthetic token from user
        SyntheticToken(tokenIn).burn(msg.sender, amountIn);
        
        // Unlock collateral from vault (amount after fee)
        vault.unlockCollateral(amountOutAfterFee, string(abi.encodePacked("BURN_", asset)));
        
        if (!keepInAMM) {
            // Check if AMM has enough PYUSD, if not, transfer from vault
            uint256 ammBalance = PYUSD.balanceOf(address(this));
            uint256 totalNeeded = amountOutAfterFee + fee;
            if (ammBalance < totalNeeded) {
                uint256 needed = totalNeeded - ammBalance;
                if (!PYUSD.transferFrom(address(vault), address(this), needed)) revert TransferFailed();
            }
            
            // Transfer PYUSD to user (amount after fee)
            if (!PYUSD.transfer(msg.sender, amountOutAfterFee)) revert TransferFailed();
        }
        
        // Collect trading fee
        _collectTradingFee(fee);
        
        // Update virtual reserves
        _updateVirtualReserves(tokenIn, amountIn, amountOutAfterFee, false);
        
        emit Swap(msg.sender, tokenIn, address(PYUSD), amountIn, amountOut, fee, false);
        
        return amountOutAfterFee;
    }

    /**
     * @dev Calculate AMM spread for cross-rate swaps
     * @param tokenIn Input token address
     * @param tokenOut Output token address
     * @param amountIn Input amount
     * @return spreadBps Spread in basis points
     */
    function _calculateAMMSpread(
        address tokenIn,
        address tokenOut,
        uint256 amountIn
    ) internal view returns (uint256 spreadBps) {
        // Base spread of 10 basis points (0.1%)
        uint256 baseSpread = 10;
        
        // Calculate size impact based on virtual reserves
        uint256 virtualReserveIn = virtualReserves[tokenIn];
        uint256 virtualReserveOut = virtualReserves[tokenOut];
        
        if (virtualReserveIn > 0 && virtualReserveOut > 0) {
            // Size impact: larger trades have higher spread
            uint256 sizeImpact = (amountIn * 100) / virtualReserveIn; // Percentage of virtual reserve
            spreadBps = baseSpread + (sizeImpact / 10); // Add up to 10 bps for size impact
        } else {
            spreadBps = baseSpread;
        }
        
        // Cap spread at 50 basis points (0.5%)
        if (spreadBps > 50) spreadBps = 50;
        
        return spreadBps;
    }
    
    /**
     * @dev Calculate swap output using constant product formula with oracle price
     */
    function _calculateSwapOut(
        uint256 amountIn,
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 oraclePrice
    ) internal pure returns (uint256 amountOut) {
        // Apply oracle price adjustment to reserves
        uint256 adjustedReserveIn = (reserveIn * oraclePrice) / 1e8;
        
        // Constant product formula: x * y = k
        uint256 amountInWithFee = amountIn * 997; // 0.3% fee
        uint256 numerator = amountInWithFee * adjustedReserveIn;
        uint256 denominator = (reserveOut * 1000) + amountInWithFee;
        
        amountOut = numerator / denominator;
    }
    
    /**
     * @dev Update virtual reserves after swap
     */
    function _updateVirtualReserves(
        address token,
        uint256 amountIn,
        uint256 amountOut,
        bool isMint
    ) internal {
        if (isMint) {
            // Minting: PYUSD -> Token
            virtualUSDReserves[token] += amountIn;
            virtualReserves[token] -= amountOut;
        } else {
            // Burning: Token -> PYUSD
            virtualReserves[token] += amountIn;
            virtualUSDReserves[token] -= amountOut;
        }
        
        emit VirtualReservesUpdated(token, virtualReserves[token], virtualUSDReserves[token]);
    }
    
    /**
     * @dev Update virtual reserves for cross-rate swap
     */
    function _updateVirtualReservesCrossRate(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 amountOut
    ) internal {
        virtualReserves[tokenIn] += amountIn;
        virtualReserves[tokenOut] -= amountOut;
        
        emit VirtualReservesUpdated(tokenIn, virtualReserves[tokenIn], virtualUSDReserves[tokenIn]);
        emit VirtualReservesUpdated(tokenOut, virtualReserves[tokenOut], virtualUSDReserves[tokenOut]);
    }
    
    /**
     * @dev Collect trading fee
     */
    function _collectTradingFee(uint256 fee) internal {
        if (fee > 0) {
            // Transfer fee to vault
            if (PYUSD.transfer(address(vault), fee)) {
                vault.collectTradingFee(fee);
                emit TradingFeeCollected(fee);
            }
        }
    }
    
    /**
     * @dev Get quote for swap
     * @param tokenIn Input token address
     * @param tokenOut Output token address
     * @param amountIn Amount of input token
     * @return amountOut Expected output amount
     * @return fee Trading fee
     */
    function getQuote(
        address tokenIn,
        address tokenOut,
        uint256 amountIn
    ) external view returns (uint256 amountOut, uint256 fee) {
        if (amountIn == 0) return (0, 0);
        
        if (tokenIn == address(PYUSD)) {
            // PYUSD -> Token
            string memory asset = tokenFactory.getAssetSymbol(tokenOut);
            (uint256 price, , ) = oracle.getPrice(asset);
            
            amountOut = _calculateSwapOut(
                amountIn,
                virtualUSDReserves[tokenOut],
                virtualReserves[tokenOut],
                price
            );
            fee = (amountIn * TRADING_FEE_BPS) / BASIS_POINTS;
        } else if (tokenOut == address(PYUSD)) {
            // Token -> PYUSD
            string memory asset = tokenFactory.getAssetSymbol(tokenIn);
            (uint256 price, , ) = oracle.getPrice(asset);
            
            amountOut = _calculateSwapOut(
                amountIn,
                virtualReserves[tokenIn],
                virtualUSDReserves[tokenIn],
                price
            );
            fee = (amountOut * TRADING_FEE_BPS) / BASIS_POINTS;
        } else {
            // Token -> Token (cross-rate)
            string memory assetIn = tokenFactory.getAssetSymbol(tokenIn);
            string memory assetOut = tokenFactory.getAssetSymbol(tokenOut);
            
            uint256 crossRate = oracle.getExchangeRate(assetIn, assetOut);
            amountOut = (amountIn * crossRate) / oracle.PRICE_PRECISION();
            fee = (amountOut * TRADING_FEE_BPS) / BASIS_POINTS;
            amountOut = amountOut - fee;
        }
    }
    
    /**
     * @dev Get virtual reserves for a token
     * @param token Token address
     * @return virtualReserve Virtual token reserve
     * @return virtualUSDReserve Virtual USD reserve
     */
    function getVirtualReserves(address token) external view returns (uint256 virtualReserve, uint256 virtualUSDReserve) {
        return (virtualReserves[token], virtualUSDReserves[token]);
    }
    
    /**
     * @dev Toggle direct cross-rate trading
     * @param enabled Whether to enable direct cross-rate trading
     */
    function setDirectCrossRateEnabled(bool enabled) external onlyOwner {
        allowDirectCrossRate = enabled;
        emit CrossRateTradingToggled(enabled);
    }
    
    /**
     * @dev Update virtual reserves for a token (admin function)
     * @param token Token address
     * @param newVirtualReserve New virtual reserve amount
     * @param newVirtualUSDReserve New virtual USD reserve amount
     */
    function updateVirtualReserves(
        address token,
        uint256 newVirtualReserve,
        uint256 newVirtualUSDReserve
    ) external onlyOwner {
        virtualReserves[token] = newVirtualReserve;
        virtualUSDReserves[token] = newVirtualUSDReserve;
        
        emit VirtualReservesUpdated(token, newVirtualReserve, newVirtualUSDReserve);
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
     * @param token Token to withdraw
     * @param amount Amount to withdraw
     */
    function emergencyWithdraw(address token, uint256 amount) external onlyOwner whenPaused {
        if (token == address(0)) {
            // Withdraw ETH
            payable(owner()).transfer(amount);
        } else {
            // Withdraw ERC20 token
            IERC20(token).transfer(owner(), amount);
        }
    }
}
