// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockUSD} from "../contracts/MockUSD.sol";
import {MockStock} from "../contracts/MockStock.sol";
import {NAVFeed} from "../contracts/NAVFeed.sol";
import {SimpleAMM} from "../contracts/SimpleAMM.sol";
import {FairFill} from "../contracts/FairFill.sol";

interface Cheats {
    function warp(uint256) external;
    function prank(address) external;
    function startPrank(address) external;
    function stopPrank() external;
    function expectRevert() external;
    function expectRevert(bytes calldata) external;
}

/// @notice Self-contained tests (no forge-std dependency; uses the raw
/// cheatcode address). Run with `forge test`.
contract FairFillTest {
    Cheats constant vm = Cheats(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    MockUSD usd;
    MockStock stock;
    NAVFeed feed;
    SimpleAMM amm;
    FairFill ff;

    address deployer = address(this);
    address alice = address(0xA11CE);
    address bob = address(0xB0B);

    int256 constant NAV = 41226400000; // $412.264, the live TSLAc mainnet NAV at build time
    uint256 constant SEED_USD = 100_000 * 1e6;
    // stock for the seed at NAV: 100000 / 412.264 = 242.5648... whole tokens (8dp)
    uint256 constant SEED_STOCK = 24256480000;

    function setUp() public {
        usd = new MockUSD(deployer);
        stock = new MockStock(deployer);
        feed = new NAVFeed(NAV, deployer);
        amm = new SimpleAMM(address(usd), address(stock));
        ff = new FairFill(address(usd), address(stock), address(amm), address(feed));

        usd.approve(address(amm), SEED_USD);
        stock.approve(address(amm), SEED_STOCK);
        amm.addLiquidity(SEED_USD, SEED_STOCK);

        // fund alice from the faucet path (she is a fresh address)
        vm.prank(alice);
        usd.faucet();
    }

    // --- helpers ---

    function _alicePlan(uint256 perBuy, uint64 interval, uint32 buys) internal returns (uint256 id) {
        vm.startPrank(alice);
        usd.approve(address(ff), perBuy * buys);
        id = ff.createPlan(perBuy, interval, buys);
        vm.stopPrank();
    }

    function assertEq(uint256 a, uint256 b, string memory m) internal pure {
        require(a == b, m);
    }

    function assertEq(int256 a, int256 b, string memory m) internal pure {
        require(a == b, m);
    }

    function assertTrue(bool c, string memory m) internal pure {
        require(c, m);
    }

    function assertApprox(uint256 a, uint256 b, uint256 tolBps, string memory m) internal pure {
        uint256 diff = a > b ? a - b : b - a;
        require(diff * 10000 <= b * tolBps, m);
    }

    // --- tests ---

    function testSeedSpotNearNav() public view {
        assertApprox(amm.spotPrice(), uint256(NAV), 50, "spot should start within 0.5% of NAV");
    }

    function testCreatePlanEscrows() public {
        uint256 before = usd.balanceOf(alice);
        uint256 id = _alicePlan(100 * 1e6, 60, 3);
        assertEq(usd.balanceOf(alice), before - 300 * 1e6, "escrow pulled");
        (address owner,,,, uint32 done,, uint256 escrow, bool active) = ff.getPlan(id);
        assertTrue(owner == alice, "owner");
        assertEq(uint256(done), 0, "no buys yet");
        assertEq(escrow, 300 * 1e6, "escrow recorded");
        assertTrue(active, "active");
    }

    function testPokeExecutesAndRecordsFill() public {
        uint256 id = _alicePlan(100 * 1e6, 60, 3);
        uint256 stockBefore = stock.balanceOf(alice);

        // bob (a stranger) pokes: anyone can trigger a due buy
        vm.prank(bob);
        uint256 fillId = ff.poke(id);

        assertEq(ff.fillCount(), 1, "one fill");
        (uint256 fPlan, address fOwner, address fExec, uint256 spent, uint256 got, uint256 execP, uint256 navP, int256 dev, uint64 ts) =
            ff.getFill(fillId);
        assertEq(fPlan, id, "fill plan");
        assertTrue(fOwner == alice, "fill owner");
        assertTrue(fExec == bob, "executor is the poker");
        assertEq(spent, 100 * 1e6, "spent");
        assertTrue(got > 0, "got stock");
        assertEq(stock.balanceOf(alice), stockBefore + got, "stock landed in owner wallet");
        assertEq(navP, uint256(NAV), "nav recorded");
        assertApprox(execP, uint256(NAV), 100, "exec price within 1% of NAV");
        assertTrue(dev <= 100 && dev >= -100, "deviation small");
        assertTrue(ts > 0, "timestamp set");
    }

    function testPokeTooEarlyReverts() public {
        uint256 id = _alicePlan(100 * 1e6, 3600, 2);
        ff.poke(id); // first buy is due immediately
        vm.expectRevert();
        ff.poke(id); // second buy is an hour away
    }

    function testScheduleAdvancesAndCompletes() public {
        uint256 id = _alicePlan(50 * 1e6, 120, 2);
        ff.poke(id);
        vm.warp(block.timestamp + 120);
        ff.poke(id);
        (,,,, uint32 done,,, bool active) = ff.getPlan(id);
        assertEq(uint256(done), 2, "both buys done");
        assertTrue(!active, "plan completed");
        assertEq(ff.fillCount(), 2, "two fills");
    }

    function testCancelRefunds() public {
        uint256 id = _alicePlan(100 * 1e6, 60, 3);
        ff.poke(id); // one buy spent 100
        uint256 before = usd.balanceOf(alice);
        vm.prank(alice);
        ff.cancelPlan(id);
        assertEq(usd.balanceOf(alice), before + 200 * 1e6, "remaining escrow refunded");
        (,,,,,,, bool active) = ff.getPlan(id);
        assertTrue(!active, "inactive after cancel");
    }

    function testCancelByStrangerReverts() public {
        uint256 id = _alicePlan(100 * 1e6, 60, 3);
        vm.prank(bob);
        vm.expectRevert();
        ff.cancelPlan(id);
    }

    function testNavGuardBlocksFarPrice() public {
        uint256 id = _alicePlan(100 * 1e6, 60, 3);
        // NAV collapses to half of the AMM price: fills must stop
        feed.updateAnswer(NAV / 2);
        vm.expectRevert();
        ff.poke(id);
    }

    function testKeeperUpdatesNav() public {
        feed.updateAnswer(NAV + 100000000); // +$1.00
        assertEq(ff.navPrice(), uint256(NAV + 100000000), "nav updated");
    }

    function testFaucetCooldown() public {
        vm.prank(bob);
        usd.faucet();
        assertEq(usd.balanceOf(bob), 1000 * 1e6, "faucet amount");
        vm.prank(bob);
        vm.expectRevert();
        usd.faucet();
    }

    function testAMMQuoteMatchesSwap() public {
        uint256 quoted = amm.quoteUSDForStock(100 * 1e6);
        usd.approve(address(amm), 100 * 1e6);
        uint256 got = amm.swapUSDForStock(100 * 1e6, quoted);
        assertEq(got, quoted, "quote == swap output");
    }
}
