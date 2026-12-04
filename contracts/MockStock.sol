// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "./MockERC20.sol";

/// @notice Test mirror of the Coinbase tokenized Tesla stock (TSLAc) on Base Sepolia.
/// 8 decimals, matching the real B20 tokenized stocks on Base mainnet.
/// The price anchor is the real TSLAc Chainlink NAV feed on Base mainnet, mirrored
/// into NAVFeed by the keeper; this token is only the testnet stand-in asset.
contract MockStock is MockERC20 {
    constructor(address holder) MockERC20("Tesla Tokenized Stock (Test Mirror)", "mTSLA", 8) {
        _mint(holder, 1_000_000 * 1e8);
    }
}
