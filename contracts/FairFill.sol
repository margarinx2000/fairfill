// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20Mini} from "./SimpleAMM.sol";

interface INAVFeed {
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}

interface ISimpleAMM {
    function quoteUSDForStock(uint256 usdIn) external view returns (uint256);
    function swapUSDForStock(uint256 usdIn, uint256 minOut) external returns (uint256);
    function spotPrice() external view returns (uint256);
}

/// @title FairFill — the public DCA agent for tokenized stocks.
/// @notice A user funds a plan once (amount per buy x number of buys, escrowed).
/// Anyone can trigger a due buy with poke(). Every executed buy is written to a
/// permanent public ledger together with the execution price and the official
/// Chainlink NAV at that moment, so every fill can be audited for fairness.
/// A buy only executes if the AMM price is within MAX_DEVIATION_BPS of the NAV:
/// the NAV is load-bearing, not decoration.
contract FairFill {
    uint256 public constant MAX_DEVIATION_BPS = 500; // 5%

    IERC20Mini public immutable usd;
    IERC20Mini public immutable stock;
    ISimpleAMM public immutable amm;
    INAVFeed public immutable feed;

    struct Plan {
        address owner;
        uint256 amountPerBuy; // tUSD, 6 decimals
        uint64 interval; // seconds between buys
        uint32 buysTotal;
        uint32 buysDone;
        uint64 nextDue;
        uint256 escrow; // tUSD still held for future buys
        bool active;
    }

    struct Fill {
        uint256 planId;
        address owner;
        address executor;
        uint256 usdSpent; // 6 decimals
        uint256 stockReceived; // 8 decimals
        uint256 execPrice; // USD per stock, 8 decimals
        uint256 navPrice; // USD per stock, 8 decimals
        int256 deviationBps; // exec vs NAV, signed
        uint64 timestamp;
    }

    Plan[] public plans;
    Fill[] public fills;
    mapping(address => uint256[]) private _plansOf;

    event PlanCreated(
        uint256 indexed planId, address indexed owner, uint256 amountPerBuy, uint64 interval, uint32 buysTotal
    );
    event FillExecuted(
        uint256 indexed fillId,
        uint256 indexed planId,
        address indexed owner,
        address executor,
        uint256 usdSpent,
        uint256 stockReceived,
        uint256 execPrice,
        uint256 navPrice,
        int256 deviationBps
    );
    event PlanCancelled(uint256 indexed planId, address indexed owner, uint256 refund);

    constructor(address _usd, address _stock, address _amm, address _feed) {
        usd = IERC20Mini(_usd);
        stock = IERC20Mini(_stock);
        amm = ISimpleAMM(_amm);
        feed = INAVFeed(_feed);
    }

    // --- plans ---

    function createPlan(uint256 amountPerBuy, uint64 interval, uint32 buysTotal)
        external
        returns (uint256 planId)
    {
        require(amountPerBuy > 0, "zero amount");
        require(interval >= 30, "interval too short");
        require(buysTotal > 0 && buysTotal <= 1000, "bad buys");
        uint256 total = amountPerBuy * buysTotal;
        require(usd.transferFrom(msg.sender, address(this), total), "escrow in");

        planId = plans.length;
        plans.push(
            Plan({
                owner: msg.sender,
                amountPerBuy: amountPerBuy,
                interval: interval,
                buysTotal: buysTotal,
                buysDone: 0,
                nextDue: uint64(block.timestamp), // first buy is due immediately
                escrow: total,
                active: true
            })
        );
        _plansOf[msg.sender].push(planId);
        emit PlanCreated(planId, msg.sender, amountPerBuy, interval, buysTotal);
    }

    function cancelPlan(uint256 planId) external {
        Plan storage p = plans[planId];
        require(p.owner == msg.sender, "not owner");
        require(p.active, "not active");
        p.active = false;
        uint256 refund = p.escrow;
        p.escrow = 0;
        if (refund > 0) {
            require(usd.transfer(msg.sender, refund), "refund");
        }
        emit PlanCancelled(planId, msg.sender, refund);
    }

    // --- the agent action: anyone can poke a due buy ---

    function navPrice() public view returns (uint256) {
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        require(answer > 0, "no nav");
        require(updatedAt > 0, "stale nav");
        return uint256(answer);
    }

    /// @notice Execution price (8 decimals) that a buy of `usdAmount` would get,
    /// derived from the AMM quote: usd (6dp) * 1e10 / stock out (8dp).
    function quotedExecPrice(uint256 usdAmount) public view returns (uint256) {
        uint256 out = amm.quoteUSDForStock(usdAmount);
        require(out > 0, "no quote");
        return (usdAmount * 1e10) / out;
    }

    function poke(uint256 planId) external returns (uint256 fillId) {
        Plan storage p = plans[planId];
        require(p.active, "not active");
        require(p.buysDone < p.buysTotal, "done");
        require(block.timestamp >= p.nextDue, "not due");
        require(p.escrow >= p.amountPerBuy, "no escrow");

        uint256 nav = navPrice();
        uint256 execPrice = quotedExecPrice(p.amountPerBuy);
        int256 deviationBps = ((int256(execPrice) - int256(nav)) * 10000) / int256(nav);
        require(deviationBps <= int256(MAX_DEVIATION_BPS) && deviationBps >= -int256(MAX_DEVIATION_BPS), "price too far from NAV");

        uint256 quotedOut = amm.quoteUSDForStock(p.amountPerBuy);
        p.escrow -= p.amountPerBuy;
        p.buysDone += 1;
        p.nextDue += p.interval;
        if (p.buysDone >= p.buysTotal) {
            p.active = false;
        }

        usd.approve(address(amm), p.amountPerBuy);
        uint256 received = amm.swapUSDForStock(p.amountPerBuy, quotedOut);
        require(stock.transfer(p.owner, received), "stock to owner");

        fillId = fills.length;
        fills.push(
            Fill({
                planId: planId,
                owner: p.owner,
                executor: msg.sender,
                usdSpent: p.amountPerBuy,
                stockReceived: received,
                execPrice: execPrice,
                navPrice: nav,
                deviationBps: deviationBps,
                timestamp: uint64(block.timestamp)
            })
        );
        emit FillExecuted(
            fillId, planId, p.owner, msg.sender, p.amountPerBuy, received, execPrice, nav, deviationBps
        );
    }

    // --- public ledger views ---

    function planCount() external view returns (uint256) {
        return plans.length;
    }

    function fillCount() external view returns (uint256) {
        return fills.length;
    }

    function getPlan(uint256 planId)
        external
        view
        returns (
            address owner,
            uint256 amountPerBuy,
            uint64 interval,
            uint32 buysTotal,
            uint32 buysDone,
            uint64 nextDue,
            uint256 escrow,
            bool active
        )
    {
        Plan storage p = plans[planId];
        return (p.owner, p.amountPerBuy, p.interval, p.buysTotal, p.buysDone, p.nextDue, p.escrow, p.active);
    }

    function getFill(uint256 fillId)
        external
        view
        returns (
            uint256 planId,
            address owner,
            address executor,
            uint256 usdSpent,
            uint256 stockReceived,
            uint256 execPrice,
            uint256 navPrice,
            int256 deviationBps,
            uint64 timestamp
        )
    {
        Fill storage f = fills[fillId];
        return (
            f.planId, f.owner, f.executor, f.usdSpent, f.stockReceived, f.execPrice, f.navPrice,
            f.deviationBps, f.timestamp
        );
    }

    function plansOf(address owner) external view returns (uint256[] memory) {
        return _plansOf[owner];
    }

    function isDue(uint256 planId) external view returns (bool) {
        Plan storage p = plans[planId];
        return p.active && p.buysDone < p.buysTotal && block.timestamp >= p.nextDue;
    }
}
