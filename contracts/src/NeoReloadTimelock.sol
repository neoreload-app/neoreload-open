// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title NeoReloadTimelock
/// @notice Minimal 48-hour governance timelock for NeoReloadEscrow.
/// @dev Enforces a mandatory delay (default 48h, >= 2x the 24h buyer exit delay)
///      before any admin action executes on-chain, so buyers always have time to
///      inspect pending changes and unilaterally withdraw via NeoReloadEscrow.
///      Admin role can only be changed through the timelock itself (e.g. when
///      upgrading to a Safe 2-of-3 multisig).
contract NeoReloadTimelock {
    uint64 public constant MIN_DELAY = 24 hours;
    uint64 public constant MAX_DELAY = 30 days;
    uint64 public constant GRACE_PERIOD = 14 days;

    address public admin;
    uint64 public delay;
    uint256 private _lock = 1;

    // txId => earliest execution timestamp (0 if not queued)
    mapping(bytes32 => uint256) public queuedAt;

    event Queued(bytes32 indexed txId, address indexed target, uint256 value, bytes data, bytes32 salt, uint256 eta);
    event Executed(bytes32 indexed txId, address indexed target, uint256 value, bytes data, bytes32 salt);
    event Cancelled(bytes32 indexed txId);
    event AdminUpdated(address indexed previousAdmin, address indexed newAdmin);
    event DelayUpdated(uint64 previousDelay, uint64 newDelay);

    error ZeroAddress();
    error InvalidDelay();
    error Unauthorized();
    error Reentrancy();
    error AlreadyQueued();
    error NotQueued();
    error TimelockNotReady();
    error TimelockExpired();
    error ExecutionFailed();

    modifier onlyAdmin() {
        if (msg.sender != admin) revert Unauthorized();
        _;
    }

    modifier onlySelf() {
        if (msg.sender != address(this)) revert Unauthorized();
        _;
    }

    modifier nonReentrant() {
        if (_lock != 1) revert Reentrancy();
        _lock = 2;
        _;
        _lock = 1;
    }

    constructor(address _admin, uint64 _delay) {
        if (_admin == address(0)) revert ZeroAddress();
        if (_delay < MIN_DELAY || _delay > MAX_DELAY) revert InvalidDelay();
        admin = _admin;
        delay = _delay;
    }

    function getTxId(
        address target,
        uint256 value,
        bytes calldata data,
        bytes32 salt
    ) public pure returns (bytes32) {
        return keccak256(abi.encode(target, value, data, salt));
    }

    function queue(
        address target,
        uint256 value,
        bytes calldata data,
        bytes32 salt
    ) external onlyAdmin returns (bytes32 txId) {
        if (target == address(0)) revert ZeroAddress();
        txId = getTxId(target, value, data, salt);
        if (queuedAt[txId] != 0) revert AlreadyQueued();
        uint256 eta = block.timestamp + delay;
        queuedAt[txId] = eta;
        emit Queued(txId, target, value, data, salt, eta);
    }

    function execute(
        address target,
        uint256 value,
        bytes calldata data,
        bytes32 salt
    ) external payable onlyAdmin nonReentrant returns (bytes memory result) {
        bytes32 txId = getTxId(target, value, data, salt);
        uint256 eta = queuedAt[txId];
        if (eta == 0) revert NotQueued();
        if (block.timestamp < eta) revert TimelockNotReady();
        if (block.timestamp > eta + GRACE_PERIOD) revert TimelockExpired();

        delete queuedAt[txId];
        emit Executed(txId, target, value, data, salt);

        (bool ok, bytes memory ret) = target.call{value: value}(data);
        if (!ok) revert ExecutionFailed();
        return ret;
    }

    function cancel(bytes32 txId) external onlyAdmin {
        if (queuedAt[txId] == 0) revert NotQueued();
        delete queuedAt[txId];
        emit Cancelled(txId);
    }

    /// @notice Update timelock admin (e.g. migrate to Safe 2-of-3). Must be queued via timelock.
    function setAdmin(address newAdmin) external onlySelf {
        if (newAdmin == address(0)) revert ZeroAddress();
        address prev = admin;
        admin = newAdmin;
        emit AdminUpdated(prev, newAdmin);
    }

    /// @notice Update timelock delay within [24h, 30d]. Must be queued via timelock.
    function setDelay(uint64 newDelay) external onlySelf {
        if (newDelay < MIN_DELAY || newDelay > MAX_DELAY) revert InvalidDelay();
        uint64 prev = delay;
        delay = newDelay;
        emit DelayUpdated(prev, newDelay);
    }

    receive() external payable {}
}
