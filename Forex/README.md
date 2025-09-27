# Forex AMM System

A comprehensive Solidity-based Automated Market Maker (AMM) for synthetic forex trading, fully collateralized in PYUSD (USD-backed stablecoin) with Pyth oracle price feeds.

## 🏗️ Architecture Overview

The system implements synthetic tokens (sEUR, sJPY, etc.) that represent oracle-priced claims on USD collateral, enabling forex trading without holding actual foreign currencies.

### Core Components

1. **ForexVault** - Single-sided USD collateral vault
2. **SyntheticToken** - ERC-20 synthetic forex tokens
3. **SyntheticTokenFactory** - Factory for creating synthetic tokens
4. **PythOracle** - Oracle integration for real-time forex prices
5. **ForexAMM** - Main AMM with virtual reserves and cross-asset trading
6. **HedgingModule** - Stub for future external hedging integration

## 🎯 Key Features

### Single-Sided USD Collateral
- Liquidity providers deposit only PYUSD
- Vault serves as backing for all synthetic FX tokens
- LPs earn trading fees from forex swaps

### Synthetic Tokens
- **sEUR, sJPY, sINR, sXAU** - Transferable ERC-20 tokens
- Minted at oracle rates when users buy with PYUSD
- Burned to unlock PYUSD when users redeem
- Usable in DeFi protocols

### Oracle Integration
- Real-time Pyth price feeds for USD/JPY, USD/EUR, etc.
- On-chain price updates with confidence intervals
- Cross-rate calculations for direct asset-to-asset swaps

### Virtual AMM
- No real FX liquidity - simulated constant-product curve
- Virtual reserves around oracle mid-price
- Provides slippage and fee dynamics like traditional AMMs
- Market depth simulation without actual currency holdings

### Cross-Asset Trading
Two swap methods supported:

**A. Burn & Mint via USD (Hub Routing)**
```
sJPY → PYUSD → sEUR
```
- Always uses USD as hub asset
- Simple, consistent exposure tracking

**B. Direct Cross-Rate Swaps**
```
sJPY → sEUR (direct)
```
- Computes cross rate: JPY/EUR = (USD/EUR) / (USD/JPY)
- Single-step trading with AMM spread + fee
- Cleaner UX for traders

## 📁 Contract Structure

```
src/
├── ForexVault.sol           # PYUSD collateral vault
├── SyntheticToken.sol       # ERC-20 synthetic tokens
├── SyntheticTokenFactory.sol # Token creation factory
├── PythOracle.sol          # Oracle price feeds
├── ForexAMM.sol            # Main AMM contract
└── HedgingModule.sol       # Hedging integration stub

test/
├── ForexAMM.t.sol          # Comprehensive test suite
└── README.md               # Test documentation

script/
└── DeployForexSystem.s.sol # Deployment script
```

## 🚀 Quick Start

### Prerequisites
- Foundry installed
- Sepolia testnet ETH for deployment
- PYUSD tokens for testing

### Installation
```bash
git clone <repository>
cd forex-contracts/Forex
forge install
```

### Deployment
```bash
# Set environment variables
export PRIVATE_KEY="your_private_key"
export RPC_URL="https://sepolia.infura.io/v3/your_key"

# Deploy the system
forge script script/DeployForexSystem.s.sol --rpc-url $RPC_URL --broadcast --verify

# Add initial liquidity
forge script script/DeployForexSystem.s.sol:DeployForexSystem --sig "addInitialLiquidity(uint256)" 100000000000 --rpc-url $RPC_URL --broadcast
```

### Testing
```bash
# Run all tests
forge test

# Run specific test
forge test --match-test testSwapPYUSDForToken

# Run with gas reporting
forge test --gas-report
```

## 💱 Trading Examples

### Basic Trading Flow

1. **Deposit PYUSD to Vault**
```solidity
vault.deposit(1000 * 1e6); // 1000 PYUSD
```

2. **Buy sEUR with PYUSD**
```solidity
amm.swapPYUSDForToken(address(sEUR), 100 * 1e6, 0); // 100 PYUSD → sEUR
```

3. **Cross-asset swap: sEUR → sJPY**
```solidity
amm.swapTokenForToken(address(sEUR), address(sJPY), sEURAmount, 0, true); // Direct cross-rate
```

4. **Redeem sJPY back to PYUSD**
```solidity
amm.swapTokenForPYUSD(address(sJPY), sJPYAmount, 0); // sJPY → PYUSD
```

### Advanced Features

**Get Quote Before Trading**
```solidity
(uint256 amountOut, uint256 fee) = amm.getQuote(address(pyusd), address(sEUR), 1000 * 1e6);
```

**Check Virtual Reserves**
```solidity
(uint256 virtualReserve, uint256 virtualUSDReserve) = amm.getVirtualReserves(address(sEUR));
```

**Monitor Vault Metrics**
```solidity
(uint256 collateral, uint256 locked, uint256 shares, uint256 fees, uint256 volume, uint256 utilization) = vault.getVaultMetrics();
```

## ⚙️ Configuration

### Trading Fees
- **Trading Fee**: 0.3% (30 basis points)
- **LP Fee**: 0.2% (20 basis points) - goes to vault
- **Protocol Fee**: 0.1% (10 basis points) - goes to protocol

### Virtual Reserves
- **Base Virtual Reserves**: 1,000,000 PYUSD per asset
- **Oracle Price Integration**: Virtual reserves adjust based on oracle prices
- **Slippage Protection**: Constant product formula with oracle price weighting

### Oracle Settings
- **Max Price Age**: 60 seconds
- **Price Precision**: 8 decimals
- **Confidence Intervals**: Tracked for risk management

## 🛡️ Security Features

### Access Control
- **Ownable**: Critical functions restricted to owner
- **Pausable**: Emergency pause functionality
- **ReentrancyGuard**: Protection against reentrancy attacks

### Risk Management
- **Collateral Tracking**: All synthetic tokens backed by locked PYUSD
- **Utilization Monitoring**: Track vault utilization ratio
- **Hedging Module**: Stub for external risk hedging

### Emergency Functions
- **Pause Trading**: Emergency stop for all trading
- **Emergency Withdraw**: Withdraw funds when paused
- **Oracle Override**: Manual price updates in emergencies

## 🔧 Development

### Adding New Assets
1. Add asset to `SyntheticTokenFactory.supportedAssets`
2. Configure Pyth price feed ID in `PythOracle`
3. Deploy new synthetic token via factory
4. Update AMM virtual reserves

### Customizing Fees
```solidity
// In ForexAMM.sol
uint256 public constant TRADING_FEE_BPS = 30; // 0.3%

// In ForexVault.sol  
uint256 public constant LP_FEE_BPS = 20; // 0.2%
```

### Oracle Integration
```solidity
// Add new price feed
oracle.addPriceFeed("CHF", priceFeedId);

// Update price
oracle.updatePrice("CHF", priceUpdateData);
```

## 📊 Monitoring & Analytics

### Key Metrics to Track
- **Vault Utilization**: `vault.getUtilizationRatio()`
- **Trading Volume**: `vault.totalTradingVolume()`
- **Fee Collection**: `vault.totalFeesCollected()`
- **Virtual Reserves**: `amm.getVirtualReserves(token)`

### Events to Monitor
- `Swap` - All trading activity
- `Deposit`/`Withdraw` - Vault liquidity changes
- `TradingFeeCollected` - Fee collection
- `VirtualReservesUpdated` - Reserve changes

## 🚨 Important Notes

### Oracle Dependencies
- System relies on Pyth oracle for pricing
- Stale prices will cause transaction failures
- Regular price updates required for smooth operation

### Collateral Requirements
- All synthetic tokens must be fully backed by PYUSD
- Vault utilization should be monitored
- Consider hedging for large exposures

### Testing Recommendations
- Test with small amounts first
- Verify oracle prices before large trades
- Monitor gas costs for price updates

## 🔮 Future Enhancements

### Planned Features
- **Dynamic Fees**: Adjust fees based on volatility
- **Liquidity Mining**: Incentivize LP participation
- **Cross-Chain Support**: Multi-chain synthetic tokens
- **Advanced Hedging**: Automated external hedging

### Integration Opportunities
- **DeFi Protocols**: Lending, yield farming with synthetic tokens
- **Options Markets**: Synthetic forex options
- **Perpetual Futures**: Leveraged forex trading

## 📞 Support

For questions, issues, or contributions:
- Create an issue in the repository
- Review the test suite for usage examples
- Check the deployment script for configuration options

## 📄 License

MIT License - see LICENSE file for details.

---

**⚠️ Disclaimer**: This is experimental software. Use at your own risk. Always test thoroughly before using with significant amounts.