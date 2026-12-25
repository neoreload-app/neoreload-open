// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC20Stake {
    function transfer(address to, uint256 value) external returns (bool);
    function transferFrom(address from, address to, uint256 value) external returns (bool);
}

/// @title NeoReloadSellerStaking (DRAFT - NOT DEPLOYED ON MAINNET)
/// @notice Security bond staking vault for NeoReload external sellers.
/// @dev Enforces an unbonding timelock so guardian multisig can slash proven
///      model-downgrade or fraud cases during the withdrawal window.
contract NeoReloadSellerStaking {
    IERC20Stake public immutable token;
    address public immutable treasury;
    address public guardian; // Safe multisig recommended

    uint64 public constant UNBONDING_DELAY = 7 days;

    struct StakeAccount {
        uint256 active;
        uint256 unbonding;
        uint64 unlockAt;
    }

    mapping(address => StakeAccount) public stakes;

    event Staked(address indexed seller, uint256 amount);
    event UnstakeRequested(address indexed seller, uint256 amount, uint64 unlockAt);
    event UnstakeFinalized(address indexed seller, uint256 amount);
    event Slashed(address indexed seller, uint256 amount, address indexed recipient, string reason);
    event GuardianUpdated(address indexed newGuardian);

    error ZeroAddress();
    error ZeroAmount();
    error Unauthorized();
    error InsufficientStake();
    error NoUnbonding();
    error StillLocked();
    error TransferFailed();

    constructor(address _token, address _treasury, address _guardian) {
        if (_token == address(0) || _treasury == address(0) || _guardian == address(0)) revert ZeroAddress();
        token = IERC20Stake(_token);
        treasury = _treasury;
        guardian = _guardian;
    }

    function stake(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        stakes[msg.sender].active += amount;
        emit Staked(msg.sender, amount);
        if (!token.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
    }

    function requestUnstake(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        StakeAccount storage acct = stakes[msg.sender];
        if (acct.active < amount) revert InsufficientStake();
        acct.active -= amount;
        acct.unbonding += amount;
        acct.unlockAt = uint64(block.timestamp) + UNBONDING_DELAY;
        emit UnstakeRequested(msg.sender, amount, acct.unlockAt);
    }

    function finalizeUnstake() external {
        StakeAccount storage acct = stakes[msg.sender];
        uint256 amount = acct.unbonding;
        if (amount == 0) revert NoUnbonding();
        if (block.timestamp < acct.unlockAt) revert StillLocked();
        acct.unbonding = 0;
        acct.unlockAt = 0;
        emit UnstakeFinalized(msg.sender, amount);
        if (!token.transfer(msg.sender, amount)) revert TransferFailed();
    }

    /// @notice Slash active or unbonding stake on proven fraud. Guardian only (multisig).
    function slash(address seller, uint256 amount, address recipient, string calldata reason) external {
        if (msg.sender != guardian) revert Unauthorized();
        if (amount == 0) revert ZeroAmount();
        address to = recipient == address(0) ? treasury : recipient;
        StakeAccount storage acct = stakes[seller];
        if (acct.active + acct.unbonding < amount) revert InsufficientStake();

        uint256 fromUnbonding = acct.unbonding >= amount ? amount : acct.unbonding;
        acct.unbonding -= fromUnbonding;
        uint256 remaining = amount - fromUnbonding;
        acct.active -= remaining;
        if (acct.unbonding == 0) acct.unlockAt = 0;

        emit Slashed(seller, amount, to, reason);
        if (!token.transfer(to, amount)) revert TransferFailed();
    }

    function setGuardian(address newGuardian) external {
        if (msg.sender != guardian) revert Unauthorized();
        if (newGuardian == address(0)) revert ZeroAddress();
        guardian = newGuardian;
        emit GuardianUpdated(newGuardian);
    }
}
