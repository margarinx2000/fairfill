// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IERC20Mini {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
}

/// @notice Tiny constant-product AMM (tUSD / mTSLA) for Base Sepolia, 0.3% fee.
/// Deployed because no testnet venue lists a tokenized-stock token; on mainnet
/// FairFill would route through Aerodrome/Uniswap instead. The fee stays in the
/// pool, so the spot price is an honest market price for the ledger to compare
/// against the Chainlink NAV.
contract SimpleAMM {
    IERC20Mini public immutable usd;
    IERC20Mini public immutable stock;

    uint256 public reserveUSD; // 6 decimals
    uint256 public reserveStock; // 8 decimals

    event LiquidityAdded(address indexed who, uint256 usdAmount, uint256 stockAmount);
    event Swap(address indexed who, uint256 usdIn, uint256 stockOut);

    constructor(address _usd, address _stock) {
        usd = IERC20Mini(_usd);
        stock = IERC20Mini(_stock);
    }

    function addLiquidity(uint256 usdAmount, uint256 stockAmount) external {
        require(usdAmount > 0 && stockAmount > 0, "zero");
        if (reserveUSD > 0) {
            // keep the existing ratio after the initial seed
            require(usdAmount * reserveStock == stockAmount * reserveUSD, "ratio");
        }
        require(usd.transferFrom(msg.sender, address(this), usdAmount), "usd in");
        require(stock.transferFrom(msg.sender, address(this), stockAmount), "stock in");
        reserveUSD += usdAmount;
        reserveStock += stockAmount;
        emit LiquidityAdded(msg.sender, usdAmount, stockAmount);
    }

    /// @notice Quote for swapping USD to stock, with the 0.3% fee applied.
    function quoteUSDForStock(uint256 usdIn) public view returns (uint256) {
        require(reserveUSD > 0 && reserveStock > 0, "no liquidity");
        uint256 inWithFee = usdIn * 997;
        return (reserveStock * inWithFee) / (reserveUSD * 1000 + inWithFee);
    }

    /// @notice Spot price of one whole stock token in USD, 8 decimals.
    function spotPrice() public view returns (uint256) {
        require(reserveStock > 0, "no liquidity");
        return (reserveUSD * 1e10) / reserveStock;
    }

    function swapUSDForStock(uint256 usdIn, uint256 minOut) external returns (uint256 out) {
        require(usdIn > 0, "zero in");
        out = quoteUSDForStock(usdIn);
        require(out >= minOut, "slippage");
        require(out < reserveStock, "pool drained");
        require(usd.transferFrom(msg.sender, address(this), usdIn), "usd in");
        reserveUSD += usdIn;
        reserveStock -= out;
        require(stock.transfer(msg.sender, out), "stock out");
        emit Swap(msg.sender, usdIn, out);
    }
}
