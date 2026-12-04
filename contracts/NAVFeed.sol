// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Chainlink AggregatorV3-compatible NAV feed for Base Sepolia.
/// The answer is mirrored by the keeper from the REAL TSLAc Chainlink NAV feed
/// on Base mainnet (0xFaf869185383a24F8cb00e27BdA6b63B9905DCb4), which is free to
/// read. Consumers read this exactly like a real Chainlink feed.
contract NAVFeed {
    address public owner;
    address public keeper;

    int256 private _answer;
    uint256 private _updatedAt;
    uint80 private _roundId;

    event AnswerUpdated(int256 indexed answer, uint80 roundId, uint256 updatedAt);
    event KeeperChanged(address indexed oldKeeper, address indexed newKeeper);

    modifier onlyKeeper() {
        require(msg.sender == keeper || msg.sender == owner, "not keeper");
        _;
    }

    constructor(int256 initialAnswer, address _keeper) {
        owner = msg.sender;
        keeper = _keeper;
        _answer = initialAnswer;
        _updatedAt = block.timestamp;
        _roundId = 1;
    }

    function setKeeper(address newKeeper) external {
        require(msg.sender == owner, "not owner");
        emit KeeperChanged(keeper, newKeeper);
        keeper = newKeeper;
    }

    function updateAnswer(int256 newAnswer) external onlyKeeper {
        require(newAnswer > 0, "bad answer");
        _answer = newAnswer;
        _updatedAt = block.timestamp;
        _roundId += 1;
        emit AnswerUpdated(newAnswer, _roundId, _updatedAt);
    }

    // --- AggregatorV3 interface ---

    function decimals() external pure returns (uint8) {
        return 8;
    }

    function description() external pure returns (string memory) {
        return "TSLA / USD NAV (mirrored from Base mainnet Chainlink)";
    }

    function version() external pure returns (uint256) {
        return 1;
    }

    function getRoundData(uint80 roundId)
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        return (roundId, _answer, _updatedAt, _updatedAt, roundId);
    }

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        return (_roundId, _answer, _updatedAt, _updatedAt, _roundId);
    }
}
