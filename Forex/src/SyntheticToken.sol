// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title SyntheticToken
 * @dev ERC-20 token representing synthetic forex assets
 * @notice These tokens are backed by PYUSD collateral in the vault
 */
contract SyntheticToken is ERC20, Ownable {
    // Token metadata (stored separately to avoid conflicts with ERC20)
    string private _symbol;
    string private _name;
    uint8 private _decimals;
    
    // Minting control
    address public minter; // Only AMM can mint/burn
    bool public mintingEnabled = true;
    
    // Events
    event MinterUpdated(address indexed oldMinter, address indexed newMinter);
    event MintingToggled(bool enabled);
    
    // Errors
    error OnlyMinter();
    error MintingDisabled();
    error ZeroAddress();
    
    constructor(
        string memory name_,
        string memory symbol_,
        uint8 decimals_,
        address _minter
    ) ERC20(name_, symbol_) Ownable(msg.sender) {
        if (_minter == address(0)) revert ZeroAddress();
        
        _name = name_;
        _symbol = symbol_;
        _decimals = decimals_;
        minter = _minter;
    }
    
    /**
     * @dev Mint synthetic tokens (only by minter)
     * @param to Address to mint tokens to
     * @param amount Amount to mint
     */
    function mint(address to, uint256 amount) external {
        if (msg.sender != minter) revert OnlyMinter();
        if (!mintingEnabled) revert MintingDisabled();
        
        _mint(to, amount);
    }
    
    /**
     * @dev Burn synthetic tokens (only by minter)
     * @param from Address to burn tokens from
     * @param amount Amount to burn
     */
    function burn(address from, uint256 amount) external {
        if (msg.sender != minter) revert OnlyMinter();
        
        _burn(from, amount);
    }
    
    /**
     * @dev Update minter address (only owner)
     * @param newMinter New minter address
     */
    function setMinter(address newMinter) external onlyOwner {
        if (newMinter == address(0)) revert ZeroAddress();
        
        address oldMinter = minter;
        minter = newMinter;
        
        emit MinterUpdated(oldMinter, newMinter);
    }
    
    /**
     * @dev Toggle minting (only owner)
     * @param enabled Whether minting is enabled
     */
    function setMintingEnabled(bool enabled) external onlyOwner {
        mintingEnabled = enabled;
        emit MintingToggled(enabled);
    }
    
    /**
     * @dev Get token info
     * @return tokenName Token name
     * @return tokenSymbol Token symbol
     * @return tokenDecimals Token decimals
     * @return currentMinter Current minter address
     */
    function getTokenInfo() external view returns (
        string memory tokenName,
        string memory tokenSymbol,
        uint8 tokenDecimals,
        address currentMinter
    ) {
        return (_name, _symbol, _decimals, minter);
    }
}

