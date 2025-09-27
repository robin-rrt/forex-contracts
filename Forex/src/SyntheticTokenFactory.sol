// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./SyntheticToken.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title SyntheticTokenFactory
 * @dev Factory contract for creating synthetic forex tokens
 * @notice Creates and manages synthetic tokens for different forex assets
 */
contract SyntheticTokenFactory is Ownable {
    // Token registry
    mapping(string => address) public tokens; // asset => token address
    mapping(address => string) public tokenAssets; // token address => asset
    string[] public supportedAssets;
    
    // Events
    event TokenCreated(string indexed asset, address indexed token, string name, string symbol);
    event AssetSupported(string indexed asset, bool supported);
    
    // Errors
    error AssetAlreadyExists();
    error AssetNotSupported();
    error ZeroAddress();
    error InvalidAsset();
    
    constructor() Ownable(msg.sender) {
        // Initialize with common forex assets
        supportedAssets = ["EUR", "JPY", "INR", "XAU"]; // Euro, Yen, Indian Rupee, Gold
    }
    
    /**
     * @dev Create a new synthetic token
     * @param asset Asset symbol (e.g., "EUR", "JPY")
     * @param name Full token name (e.g., "Synthetic Euro")
     * @param symbol Token symbol (e.g., "sEUR")
     * @param decimals Token decimals
     * @param minter Minter address (AMM contract)
     */
    function createToken(
        string calldata asset,
        string calldata name,
        string calldata symbol,
        uint8 decimals,
        address minter
    ) external onlyOwner returns (address) {
        if (tokens[asset] != address(0)) revert AssetAlreadyExists();
        if (minter == address(0)) revert ZeroAddress();
        if (!isAssetSupported(asset)) revert AssetNotSupported();
        
        // Deploy new synthetic token
        SyntheticToken token = new SyntheticToken(name, symbol, decimals, minter);
        
        // Register token
        tokens[asset] = address(token);
        tokenAssets[address(token)] = asset;
        
        emit TokenCreated(asset, address(token), name, symbol);
        
        return address(token);
    }
    
    /**
     * @dev Add support for a new asset
     * @param asset Asset symbol
     */
    function addSupportedAsset(string calldata asset) external onlyOwner {
        if (bytes(asset).length == 0) revert InvalidAsset();
        
        // Check if asset already exists
        for (uint256 i = 0; i < supportedAssets.length; i++) {
            if (keccak256(bytes(supportedAssets[i])) == keccak256(bytes(asset))) {
                return; // Already supported
            }
        }
        
        supportedAssets.push(asset);
        emit AssetSupported(asset, true);
    }
    
    /**
     * @dev Remove support for an asset
     * @param asset Asset symbol
     */
    function removeSupportedAsset(string calldata asset) external onlyOwner {
        if (bytes(asset).length == 0) revert InvalidAsset();
        
        // Find and remove asset
        for (uint256 i = 0; i < supportedAssets.length; i++) {
            if (keccak256(bytes(supportedAssets[i])) == keccak256(bytes(asset))) {
                // Move last element to current position
                supportedAssets[i] = supportedAssets[supportedAssets.length - 1];
                supportedAssets.pop();
                emit AssetSupported(asset, false);
                return;
            }
        }
    }
    
    /**
     * @dev Check if asset is supported
     * @param asset Asset symbol
     * @return supported Whether asset is supported
     */
    function isAssetSupported(string calldata asset) public view returns (bool supported) {
        for (uint256 i = 0; i < supportedAssets.length; i++) {
            if (keccak256(bytes(supportedAssets[i])) == keccak256(bytes(asset))) {
                return true;
            }
        }
        return false;
    }
    
    /**
     * @dev Get token address for asset
     * @param asset Asset symbol
     * @return tokenAddress Token contract address
     */
    function getTokenAddress(string calldata asset) external view returns (address tokenAddress) {
        return tokens[asset];
    }
    
    /**
     * @dev Get asset symbol for token
     * @param token Token contract address
     * @return asset Asset symbol
     */
    function getAssetSymbol(address token) external view returns (string memory asset) {
        return tokenAssets[token];
    }
    
    /**
     * @dev Get all supported assets
     * @return assets Array of supported asset symbols
     */
    function getAllSupportedAssets() external view returns (string[] memory assets) {
        return supportedAssets;
    }
    
    /**
     * @dev Get all created tokens
     * @return tokenAddresses Array of token addresses
     * @return assetSymbols Array of corresponding asset symbols
     */
    function getAllTokens() external view returns (address[] memory tokenAddresses, string[] memory assetSymbols) {
        uint256 count = 0;
        
        // Count created tokens
        for (uint256 i = 0; i < supportedAssets.length; i++) {
            if (tokens[supportedAssets[i]] != address(0)) {
                count++;
            }
        }
        
        // Create arrays
        tokenAddresses = new address[](count);
        assetSymbols = new string[](count);
        
        // Fill arrays
        uint256 index = 0;
        for (uint256 i = 0; i < supportedAssets.length; i++) {
            if (tokens[supportedAssets[i]] != address(0)) {
                tokenAddresses[index] = tokens[supportedAssets[i]];
                assetSymbols[index] = supportedAssets[i];
                index++;
            }
        }
    }
    
    /**
     * @dev Batch create tokens for all supported assets
     * @param minter Minter address (AMM contract)
     */
    function createAllTokens(address minter) external onlyOwner {
        if (minter == address(0)) revert ZeroAddress();
        
        // Create tokens for common forex assets
        if (tokens["EUR"] == address(0)) {
            this.createToken("EUR", "Synthetic Euro", "sEUR", 6, minter);
        }
        
        if (tokens["JPY"] == address(0)) {
            this.createToken("JPY", "Synthetic Japanese Yen", "sJPY", 2, minter);
        }
        
        if (tokens["INR"] == address(0)) {
            this.createToken("INR", "Synthetic Indian Rupee", "sINR", 2, minter);
        }
        
        if (tokens["XAU"] == address(0)) {
            this.createToken("XAU", "Synthetic Gold", "sXAU", 8, minter);
        }
    }
}

