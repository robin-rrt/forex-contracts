// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@pythnetwork/pyth-sdk-solidity/IPyth.sol";
import "@pythnetwork/pyth-sdk-solidity/PythStructs.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title PythOracle
 * @dev Oracle module for fetching forex prices from Pyth Network
 * @notice Provides real-time forex rates for synthetic asset pricing
 */
contract PythOracle is Ownable {
    // Pyth contract address (Sepolia testnet)
    IPyth public constant PYTH = IPyth(0xDd24F84d36BF92C65F92307595335bdFab5Bbd21);
    
    // Price feed IDs for different forex pairs (Sepolia testnet)
    mapping(string => bytes32) public priceFeedIds;
    
    // Price cache with timestamps
    mapping(string => PythStructs.Price) public priceCache;
    mapping(string => uint256) public lastUpdateTime;
    
    // Configuration
    uint256 public constant MAX_PRICE_AGE = 60; // 60 seconds max price age
    uint256 public constant PRICE_PRECISION = 1e8; // 8 decimal precision
    
    // Events
    event PriceUpdated(string indexed asset, int64 price, uint64 conf, int32 expo);
    event PriceFeedAdded(string indexed asset, bytes32 priceFeedId);
    event PriceFeedRemoved(string indexed asset);
    
    // Errors
    error InvalidPriceFeed();
    error StalePrice();
    error InsufficientFee();
    error PriceUpdateFailed();
    
    // Events
    event PriceUpdateFailedEvent(string asset, string reason);
    
    constructor() Ownable(msg.sender) {
        // Initialize price feed IDs for common forex pairs (Sepolia testnet)
        // Note: These are example IDs, replace with actual Pyth price feed IDs
        priceFeedIds["EUR"] = 0xa995d00bb36a63cef7fd2c287dc105fc8f3d93779f062f09551b0af3e81ec30b;
        priceFeedIds["JPY"] = 0xef2c98c804ba503c6a707e38be4dfbb16683775f195b091252bf24693042fd52;
        priceFeedIds["INR"] = 0x0ac0f9a2886fc2dd708bc66cc2cea359052ce89d324f45d95fadbc6c4fcf1809;
        priceFeedIds["XAU"] = 0x765d2ba906dbc32ca17cc11f5310a89e9ee1f6420508c63861f2f8ba4ee34bb2;
    }
    
    /**
     * @dev Add a new price feed
     * @param asset Asset symbol (e.g., "EUR", "JPY")
     * @param priceFeedId Pyth price feed ID
     */
    function addPriceFeed(string calldata asset, bytes32 priceFeedId) external onlyOwner {
        if (priceFeedId == bytes32(0)) revert InvalidPriceFeed();
        
        priceFeedIds[asset] = priceFeedId;
        emit PriceFeedAdded(asset, priceFeedId);
    }
    
    /**
     * @dev Remove a price feed
     * @param asset Asset symbol
     */
    function removePriceFeed(string calldata asset) external onlyOwner {
        delete priceFeedIds[asset];
        delete priceCache[asset];
        delete lastUpdateTime[asset];
        emit PriceFeedRemoved(asset);
    }
    
    /**
     * @dev Update price for an asset
     * @param asset Asset symbol
     * @param priceUpdateData Pyth price update data
     */
    function updatePrice(string calldata asset, bytes[] calldata priceUpdateData) external payable {
        bytes32 priceFeedId = priceFeedIds[asset];
        if (priceFeedId == bytes32(0)) revert InvalidPriceFeed();
        
        // Update price using Pyth
        uint256 fee = PYTH.getUpdateFee(priceUpdateData);
        require(msg.value >= fee, "Insufficient fee");
        
        PYTH.updatePriceFeeds{value: fee}(priceUpdateData);
        
        // Cache the updated price
        PythStructs.Price memory price = PYTH.getPriceUnsafe(priceFeedId);
        priceCache[asset] = price;
        lastUpdateTime[asset] = block.timestamp;
        
        emit PriceUpdated(asset, price.price, price.conf, price.expo);
    }
    
    /**
     * @dev Get current price for an asset
     * @param asset Asset symbol
     * @return price Price in USD (scaled by 1e8)
     * @return confidence Confidence interval
     * @return timestamp Last update timestamp
     */
    function getPrice(string calldata asset) external view returns (
        uint256 price,
        uint256 confidence,
        uint256 timestamp
    ) {
        bytes32 priceFeedId = priceFeedIds[asset];
        if (priceFeedId == bytes32(0)) revert InvalidPriceFeed();
        
        PythStructs.Price memory pythPrice = PYTH.getPriceUnsafe(priceFeedId);
        
        // // Check if price is not too old
        // if (block.timestamp - pythPrice.publishTime > MAX_PRICE_AGE) {
        //     revert StalePrice();
        // }
        
        // Convert price to uint256 (handle negative prices)
        if (pythPrice.price < 0) {
            price = uint256(uint64(-pythPrice.price));
        } else {
            price = uint256(uint64(pythPrice.price));
        }
        
        confidence = uint256(pythPrice.conf);
        timestamp = pythPrice.publishTime;
    }
    
    /**
     * @dev Get cached price for an asset
     * @param asset Asset symbol
     * @return price Cached price in USD (scaled by 1e8)
     * @return confidence Confidence interval
     * @return timestamp Last update timestamp
     */
    function getCachedPrice(string calldata asset) external view returns (
        uint256 price,
        uint256 confidence,
        uint256 timestamp
    ) {
        PythStructs.Price memory cachedPrice = priceCache[asset];
        
        // Check if cache is not too old
        // if (block.timestamp - lastUpdateTime[asset] > MAX_PRICE_AGE) {
        //     revert StalePrice();
        // }
        
        // Convert price to uint256
        if (cachedPrice.price < 0) {
            price = uint256(uint64(-cachedPrice.price));
        } else {
            price = uint256(uint64(cachedPrice.price));
        }
        
        confidence = uint256(cachedPrice.conf);
        timestamp = lastUpdateTime[asset];
    }
    
    /**
     * @dev Get exchange rate between two assets
     * @param fromAsset Source asset symbol
     * @param toAsset Target asset symbol
     * @return rate Exchange rate (fromAsset/toAsset)
     */
    function getExchangeRate(string calldata fromAsset, string calldata toAsset) external view returns (uint256 rate) {
        (uint256 fromPrice,,) = this.getPrice(fromAsset);
        (uint256 toPrice,,) = this.getPrice(toAsset);
        
        if (toPrice == 0) revert InvalidPriceFeed();
        
        // Calculate exchange rate: fromPrice / toPrice
        rate = (fromPrice * PRICE_PRECISION) / toPrice;
    }
    
    /**
     * @dev Convert amount from one asset to another
     * @param amount Amount to convert
     * @param fromAsset Source asset symbol
     * @param toAsset Target asset symbol
     * @return convertedAmount Converted amount
     */
    function convertAmount(
        uint256 amount,
        string calldata fromAsset,
        string calldata toAsset
    ) external view returns (uint256 convertedAmount) {
        uint256 rate = this.getExchangeRate(fromAsset, toAsset);
        convertedAmount = (amount * rate) / PRICE_PRECISION;
    }
    
    /**
     * @dev Check if price feed exists for asset
     * @param asset Asset symbol
     * @return exists Whether price feed exists
     */
    function hasPriceFeed(string calldata asset) external view returns (bool exists) {
        return priceFeedIds[asset] != bytes32(0);
    }
    
    /**
     * @dev Get all supported assets
     * @return assets Array of supported asset symbols
     */
    function getSupportedAssets() external view returns (string[] memory assets) {
        // This would need to be maintained separately or derived from priceFeedIds
        // For now, return hardcoded list
        assets = new string[](4);
        assets[0] = "EUR";
        assets[1] = "JPY";
        assets[2] = "INR";
        assets[3] = "XAU";
    }
    
    /**
     * @dev Get price feed ID for asset
     * @param asset Asset symbol
     * @return priceFeedId Pyth price feed ID
     */
    function getPriceFeedId(string calldata asset) external view returns (bytes32 priceFeedId) {
        return priceFeedIds[asset];
    }
    
    /**
     * @dev Update prices using Pyth price update data
     * @param priceUpdate The encoded data to update the contract with the latest price
     * @notice This method fetches price updates from Pyth and updates on-chain prices
     * @notice Requires ETH payment for the update fee
     */
    function updatePrices(bytes[] calldata priceUpdate) external payable {
        // Get the required fee for the price update
        uint256 fee = PYTH.getUpdateFee(priceUpdate);
        
        // Check if enough ETH was sent
        if (msg.value < fee) {
            revert InsufficientFee();
        }
        
        // Submit the price update to Pyth
        try PYTH.updatePriceFeeds{value: fee}(priceUpdate) {
            // Update our price cache for all supported assets
            _updatePriceCache();
        } catch {
            revert PriceUpdateFailed();
        }
        
        // Refund any excess ETH
        if (msg.value > fee) {
            payable(msg.sender).transfer(msg.value - fee);
        }
    }
    
    /**
     * @dev Update prices for specific assets using Pyth price update data
     * @param priceUpdate The encoded data to update the contract with the latest price
     * @param assets Array of asset symbols to update
     * @notice This method updates prices for specific assets only
     */
    function updatePricesForAssets(
        bytes[] calldata priceUpdate,
        string[] calldata assets
    ) external payable {
        // Get the required fee for the price update
        uint256 fee = PYTH.getUpdateFee(priceUpdate);
        
        // Check if enough ETH was sent
        if (msg.value < fee) {
            revert InsufficientFee();
        }
        
        // Submit the price update to Pyth
        try PYTH.updatePriceFeeds{value: fee}(priceUpdate) {
            // Update price cache for specified assets only
            for (uint256 i = 0; i < assets.length; i++) {
                _updateSinglePriceCache(assets[i]);
            }
        } catch {
            revert PriceUpdateFailed();
        }
        
        // Refund any excess ETH
        if (msg.value > fee) {
            payable(msg.sender).transfer(msg.value - fee);
        }
    }
    
    /**
     * @dev Get the required fee for a price update
     * @param priceUpdate The encoded price update data
     * @return fee The required fee in wei
     */
    function getUpdateFee(bytes[] calldata priceUpdate) external view returns (uint256 fee) {
        return PYTH.getUpdateFee(priceUpdate);
    }
    
    /**
     * @dev Get price with freshness check (requires recent price update)
     * @param asset Asset symbol
     * @param maxAge Maximum age of price in seconds
     * @return price Current price
     * @return confidence Confidence interval
     * @return expo Price exponent
     * @notice This method requires the price to be updated within maxAge seconds
     */
    function getPriceNoOlderThan(
        string calldata asset,
        uint256 maxAge
    ) external view returns (uint256 price, uint256 confidence, uint256 expo) {
        bytes32 priceFeedId = priceFeedIds[asset];
        if (priceFeedId == bytes32(0)) {
            revert InvalidPriceFeed();
        }
        
        // Get price from Pyth with freshness check
        PythStructs.Price memory pythPrice = PYTH.getPriceNoOlderThan(priceFeedId, maxAge);
        
        // Convert price to uint256
        if (pythPrice.price < 0) {
            price = uint256(uint64(-pythPrice.price));
        } else {
            price = uint256(uint64(pythPrice.price));
        }
        
        confidence = uint256(pythPrice.conf);
        expo = uint256(uint32(pythPrice.expo));
        
        return (price, confidence, expo);
    }
    
    /**
     * @dev Internal function to update price cache for all supported assets
     */
    function _updatePriceCache() internal {
        string[] memory assets = new string[](4);
        assets[0] = "EUR";
        assets[1] = "JPY";
        assets[2] = "INR";
        assets[3] = "XAU";
        
        for (uint256 i = 0; i < assets.length; i++) {
            _updateSinglePriceCache(assets[i]);
        }
    }
    
    /**
     * @dev Internal function to update price cache for a single asset
     * @param asset Asset symbol
     */
    function _updateSinglePriceCache(string memory asset) internal {
        bytes32 priceFeedId = priceFeedIds[asset];
        if (priceFeedId == bytes32(0)) {
            return; // Skip if no price feed ID
        }
        
        try PYTH.getPriceUnsafe(priceFeedId) returns (PythStructs.Price memory pythPrice) {
            priceCache[asset] = pythPrice;
            lastUpdateTime[asset] = block.timestamp;
            
            emit PriceUpdated(asset, pythPrice.price, pythPrice.conf, pythPrice.expo);
        } catch {
            emit PriceUpdateFailedEvent(asset, "Failed to fetch price from Pyth");
        }
    }
    
    /**
     * @dev Emergency function to update price cache manually
     * @param asset Asset symbol
     * @param price Price value
     * @param confidence Confidence interval
     * @param expo Price exponent
     */
    function emergencyUpdatePrice(
        string calldata asset,
        int64 price,
        uint64 confidence,
        int32 expo
    ) external onlyOwner {
        priceCache[asset] = PythStructs.Price({
            price: price,
            conf: confidence,
            expo: expo,
            publishTime: uint64(block.timestamp)
        });
        lastUpdateTime[asset] = block.timestamp;
        
        emit PriceUpdated(asset, price, confidence, expo);
    }
    
    /**
     * @dev Withdraw excess ETH (update fees)
     */
    function withdrawETH() external onlyOwner {
        payable(owner()).transfer(address(this).balance);
    }
}

