// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC20Minimal {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 value) external returns (bool);
}

/// @title NeoReloadVesting (DRAFT - NOT DEPLOYED ON MAINNET)
/// @notice Immutable cliff + linear vesting vault for $NEORL team/treasury allocations.
/// @dev Example Team schedule: cliffDuration = 365 days, linearDuration = 1095 days (total 4 years).
contract NeoReloadVesting {
    IERC20Minimal public immutable token;
    address public immutable beneficiary;
    uint64 public immutable start;
    uint64 public immutable cliffEnd;
    uint64 public immutable end;

    uint256 public released;

    event Released(address indexed beneficiary, uint256 amount);

    error ZeroAddress();
    error InvalidSchedule();
    error NothingToRelease();
    error TransferFailed();

    constructor(
        address _token,
        address _beneficiary,
        uint64 _start,
        uint64 _cliffDuration,
        uint64 _linearDuration
    ) {
        if (_token == address(0) || _beneficiary == address(0)) revert ZeroAddress();
        if (_linearDuration == 0) revert InvalidSchedule();
        token = IERC20Minimal(_token);
        beneficiary = _beneficiary;
        start = _start;
        cliffEnd = _start + _cliffDuration;
        end = _start + _cliffDuration + _linearDuration;
    }

    function vestedAmount(uint64 timestamp) public view returns (uint256) {
        uint256 total = token.balanceOf(address(this)) + released;
        if (timestamp < cliffEnd) return 0;
        if (timestamp >= end) return total;
        uint256 elapsed = timestamp - cliffEnd;
        uint256 duration = end - cliffEnd;
        return (total * elapsed) / duration;
    }

    function releasable() public view returns (uint256) {
        uint256 vested = vestedAmount(uint64(block.timestamp));
        return vested > released ? vested - released : 0;
    }

    function release() external {
        uint256 amount = releasable();
        if (amount == 0) revert NothingToRelease();
        released += amount;
        emit Released(beneficiary, amount);
        if (!token.transfer(beneficiary, amount)) revert TransferFailed();
    }
}
