// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockUSD} from "../contracts/MockUSD.sol";
import {MockStock} from "../contracts/MockStock.sol";
import {NAVFeed} from "../contracts/NAVFeed.sol";
import {SimpleAMM} from "../contracts/SimpleAMM.sol";
import {FairFill} from "../contracts/FairFill.sol";

interface VmEnv {
    function envUint(string calldata) external returns (uint256);
    function envAddress(string calldata) external returns (address);
    function startBroadcast(uint256) external;
    function stopBroadcast() external;
}

/// @notice Deploys the full FairFill stack to Base Sepolia and seeds the AMM.
/// Env: DEPLOYER_KEY (uint), NAV_ANSWER (int, 8dp, copied from the real mainnet
/// TSLAc Chainlink feed just before deployment).
contract Deploy {
    VmEnv constant vm = VmEnv(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    function run() external returns (address, address, address, address, address) {
        uint256 key = vm.envUint("DEPLOYER_KEY");
        int256 nav = int256(vm.envUint("NAV_ANSWER"));
        address deployer = vm.envAddress("DEPLOYER_ADDRESS");

        vm.startBroadcast(key);

        MockUSD usd = new MockUSD(deployer);
        MockStock stock = new MockStock(deployer);
        NAVFeed feed = new NAVFeed(nav, deployer);
        SimpleAMM amm = new SimpleAMM(address(usd), address(stock));
        FairFill ff = new FairFill(address(usd), address(stock), address(amm), address(feed));

        // Seed the pool at the NAV price: 100,000 tUSD against 100000/NAV stock.
        uint256 seedUSD = 100_000 * 1e6;
        uint256 seedStock = (seedUSD * 1e10) / uint256(nav); // 8dp stock amount
        usd.approve(address(amm), seedUSD);
        stock.approve(address(amm), seedStock);
        amm.addLiquidity(seedUSD, seedStock);

        vm.stopBroadcast();
        return (address(usd), address(stock), address(feed), address(amm), address(ff));
    }
}
