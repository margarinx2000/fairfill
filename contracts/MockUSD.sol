// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "./MockERC20.sol";

/// @notice Test dollar for FairFill on Base Sepolia (6 decimals, like real USDC).
/// The deployer receives a seed supply for AMM liquidity; everyone else uses the
/// public faucet so any visitor can try FairFill with zero friction.
contract MockUSD is MockERC20 {
    uint256 public constant FAUCET_AMOUNT = 1_000 * 1e6; // 1,000 tUSD
    uint256 public constant FAUCET_COOLDOWN = 1 hours;

    mapping(address => uint256) public lastFaucet;

    event Faucet(address indexed who, uint256 amount);

    constructor(address seedHolder) MockERC20("FairFill Test Dollar", "tUSD", 6) {
        _mint(seedHolder, 10_000_000 * 1e6);
    }

    function faucet() external {
        require(
            lastFaucet[msg.sender] == 0 || block.timestamp >= lastFaucet[msg.sender] + FAUCET_COOLDOWN,
            "cooldown"
        );
        lastFaucet[msg.sender] = block.timestamp;
        _mint(msg.sender, FAUCET_AMOUNT);
        emit Faucet(msg.sender, FAUCET_AMOUNT);
    }
}
