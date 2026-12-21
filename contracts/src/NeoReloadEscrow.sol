// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20EIP3009} from "./interfaces/IERC20EIP3009.sol";

/// @title NeoReloadEscrow
/// @notice Non-custodial USDC escrow for NeoReload multi-seller AI inference marketplace.
/// @dev Enforces:
///  - Per-buyer spending allowance cap & expiry (revocable anytime by buyer)
///  - Gasless deposits via USDC EIP-3009 transferWithAuthorization
///  - On-chain daily global claim cap for the hot settler key
///  - Fee locked at 1% (100 bps) by default, hard-capped at 3% (300 bps) for owner multisig only
///  - Seller claim timelock (default 24h, probation 72h) so guardian can cancel fraudulent claims
///  - Unilateral buyer exit after buyerExitDelay with zero operator signature required
contract NeoReloadEscrow {
    // -------------------------------------------------------------------------
    // Constants & Immutables
    // -------------------------------------------------------------------------
    uint256 public constant BPS_DENOMINATOR = 10_000;
    uint256 public constant MAX_FEE_BPS = 300; // Hard cap: 3.00%
    uint64 public constant MAX_BUYER_EXIT_DELAY = 72 hours;
    uint64 public constant MAX_SELLER_TIMELOCK = 7 days;

    IERC20EIP3009 public immutable usdc;
    address public immutable treasury;

    // -------------------------------------------------------------------------
    // Roles & Governance Config
    // -------------------------------------------------------------------------
    address public owner;     // Multisig recommended
    address public pendingOwner;
    address public settler;   // Hot key allowed ONLY to call settleBatch up to dailyClaimCap
    address public guardian;  // Emergency pause & cancel pending fraudulent claims

    uint256 public feeBps = 100; // 1.00% default
    uint256 public dailyClaimCap;
    uint64 public defaultSellerTimelock = 24 hours;
    uint64 public probationSellerTimelock = 72 hours;
    uint64 public buyerExitDelay = 24 hours;
    bool public paused;

    uint256 private _reentrancyLock = 1;

    // -------------------------------------------------------------------------
    // State
    // -------------------------------------------------------------------------
    struct BuyerAccount {
        uint256 balance;          // Available escrowed USDC (excluding pending exit & pending claims)
        uint256 allowanceCap;     // Max cumulative spend authorized by buyer
        uint256 allowanceSpent;   // Cumulative spend claimed under current allowance epoch
        uint64 allowanceExpiry;   // Timestamp after which claims cannot execute
        uint256 pendingExit;      // USDC locked for unilateral buyer withdrawal
        uint64 exitReadyAt;       // Timestamp when buyer can finalizeWithdraw()
    }

    struct PendingClaim {
        address buyer;
        address seller;
        uint256 sellerNet;
        uint256 fee;
        uint64 releaseAt;
        bool finalized;
        bool cancelled;
    }

    struct ClaimInput {
        address buyer;
        address seller;
        uint256 amount;
        bytes32 batchId;
    }

    mapping(address => BuyerAccount) public buyers;
    mapping(address => bool) public sellerRegistered;
    mapping(address => bool) public sellerProbation;
    mapping(address => uint256) public sellerWithdrawable;
    uint256 public treasuryWithdrawable;

    mapping(uint256 => uint256) public dailyClaimed; // utcDay => amount
    mapping(bytes32 => bool) public usedClaimKey;    // keccak256(buyer, seller, batchId) => used

    uint256 public nextClaimId = 1;
    mapping(uint256 => PendingClaim) public pendingClaims;

    // -------------------------------------------------------------------------
    // Events
    // -------------------------------------------------------------------------
    event Deposited(address indexed buyer, uint256 amount, uint256 allowanceCap, uint64 allowanceExpiry, bool gasless);
    event AllowanceUpdated(address indexed buyer, uint256 allowanceCap, uint64 allowanceExpiry);
    event WithdrawRequested(address indexed buyer, uint256 amount, uint64 readyAt);
    event WithdrawFinalized(address indexed buyer, uint256 amount);
    event SellerStatusUpdated(address indexed seller, bool registered, bool probation);
    event ClaimQueued(uint256 indexed claimId, address indexed buyer, address indexed seller, bytes32 batchId, uint256 sellerNet, uint256 fee, uint64 releaseAt);
    event ClaimReleased(uint256 indexed claimId, address indexed seller, uint256 sellerNet, uint256 fee);
    event ClaimCancelled(uint256 indexed claimId, address indexed buyer, address indexed seller, uint256 refundedAmount);
    event SellerWithdrawn(address indexed seller, uint256 amount);
    event TreasuryWithdrawn(address indexed treasury, uint256 amount);
    event FeeUpdated(uint256 newFeeBps);
    event DailyClaimCapUpdated(uint256 newCap);
    event RolesUpdated(address settler, address guardian);
    event DelaysUpdated(uint64 defaultSellerTimelock, uint64 probationSellerTimelock, uint64 buyerExitDelay);
    event Paused(bool isPaused);
    event OwnershipTransferStarted(address indexed currentOwner, address indexed pendingOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    // -------------------------------------------------------------------------
    // Errors
    // -------------------------------------------------------------------------
    error ZeroAddress();
    error ZeroAmount();
    error Unauthorized();
    error ContractPaused();
    error Reentrancy();
    error FeeTooHigh();
    error DelayTooLong();
    error InvalidAllowance();
    error SellerNotRegistered();
    error AllowanceExpired();
    error AllowanceExceeded();
    error InsufficientBalance();
    error DailyCapExceeded();
    error DuplicateClaim();
    error ClaimNotFound();
    error ClaimAlreadyHandled();
    error ClaimLocked();
    error ExitNotReady();
    error NoPendingExit();
    error TransferFailed();

    // -------------------------------------------------------------------------
    // Modifiers
    // -------------------------------------------------------------------------
    modifier nonReentrant() {
        if (_reentrancyLock != 1) revert Reentrancy();
        _reentrancyLock = 2;
        _;
        _reentrancyLock = 1;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlySettler() {
        if (msg.sender != settler) revert Unauthorized();
        _;
    }

    modifier onlyGuardianOrOwner() {
        if (msg.sender != guardian && msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier whenNotPaused() {
        if (paused) revert ContractPaused();
        _;
    }

    // -------------------------------------------------------------------------
    // Constructor
    // -------------------------------------------------------------------------
    constructor(
        address _usdc,
        address _treasury,
        address _owner,
        address _settler,
        address _guardian,
        uint256 _dailyClaimCap
    ) {
        if (
            _usdc == address(0) ||
            _treasury == address(0) ||
            _owner == address(0) ||
            _settler == address(0) ||
            _guardian == address(0)
        ) revert ZeroAddress();

        usdc = IERC20EIP3009(_usdc);
        treasury = _treasury;
        owner = _owner;
        settler = _settler;
        guardian = _guardian;
        dailyClaimCap = _dailyClaimCap;
    }

    // -------------------------------------------------------------------------
    // Buyer Functions (Non-Custodial)
    // -------------------------------------------------------------------------

    /// @notice Deposit USDC directly (requires prior ERC20 approve).
    function deposit(
        uint256 amount,
        uint256 allowanceCap,
        uint64 allowanceExpiry
    ) external nonReentrant whenNotPaused {
        if (amount == 0) revert ZeroAmount();
        _creditDeposit(msg.sender, amount, allowanceCap, allowanceExpiry, false);
        _safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @notice Gasless deposit via USDC EIP-3009 transferWithAuthorization.
    ///         Allows buyers with $0 ETH on Base to fund escrow via relayer.
    function depositWithAuthorization(
        address buyer,
        uint256 amount,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s,
        uint256 allowanceCap,
        uint64 allowanceExpiry
    ) external nonReentrant whenNotPaused {
        if (buyer == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (allowanceCap > 0 && allowanceExpiry <= block.timestamp) revert InvalidAllowance();
        // Security invariant: an unauthenticated relayer submitting a buyer's EIP-3009
        // signature cannot grant an allowance exceeding the newly deposited amount.
        // Buyers can modify their global allowance directly via setAllowance().
        if (allowanceCap > amount) revert InvalidAllowance();

        BuyerAccount storage acct = buyers[buyer];
        acct.balance += amount;
        if (allowanceCap > 0) {
            if (acct.allowanceExpiry > block.timestamp) {
                uint256 remaining = acct.allowanceCap > acct.allowanceSpent
                    ? acct.allowanceCap - acct.allowanceSpent
                    : 0;
                acct.allowanceCap = remaining + allowanceCap;
                acct.allowanceSpent = 0;
                if (allowanceExpiry > acct.allowanceExpiry) {
                    acct.allowanceExpiry = allowanceExpiry;
                }
            } else {
                acct.allowanceCap = allowanceCap;
                acct.allowanceSpent = 0;
                acct.allowanceExpiry = allowanceExpiry;
            }
        }
        emit Deposited(buyer, amount, acct.allowanceCap, acct.allowanceExpiry, true);

        usdc.transferWithAuthorization(buyer, address(this), amount, validAfter, validBefore, nonce, v, r, s);
    }

    /// @notice Update or revoke (set cap=0) the spending allowance for the caller.
    function setAllowance(uint256 allowanceCap, uint64 allowanceExpiry) external {
        BuyerAccount storage acct = buyers[msg.sender];
        if (allowanceCap > 0 && allowanceExpiry <= block.timestamp) revert InvalidAllowance();
        acct.allowanceCap = allowanceCap;
        acct.allowanceSpent = 0;
        acct.allowanceExpiry = allowanceExpiry;
        emit AllowanceUpdated(msg.sender, allowanceCap, allowanceExpiry);
    }

    /// @notice Start unilateral withdrawal. No operator signature required.
    function requestWithdraw(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        BuyerAccount storage acct = buyers[msg.sender];
        if (acct.balance < amount) revert InsufficientBalance();

        acct.balance -= amount;
        acct.pendingExit += amount;
        acct.exitReadyAt = uint64(block.timestamp) + buyerExitDelay;

        // Immediately stop new claims if buyer requests full exit
        if (acct.balance == 0) {
            acct.allowanceCap = 0;
            acct.allowanceExpiry = 0;
        }

        emit WithdrawRequested(msg.sender, amount, acct.exitReadyAt);
    }

    /// @notice Finalize unilateral withdrawal after buyerExitDelay has elapsed.
    function finalizeWithdraw() external nonReentrant {
        BuyerAccount storage acct = buyers[msg.sender];
        uint256 amount = acct.pendingExit;
        if (amount == 0) revert NoPendingExit();
        if (block.timestamp < acct.exitReadyAt) revert ExitNotReady();

        acct.pendingExit = 0;
        acct.exitReadyAt = 0;

        emit WithdrawFinalized(msg.sender, amount);
        _safeTransfer(msg.sender, amount);
    }

    // -------------------------------------------------------------------------
    // Settlement Functions (Capped Hot Key + Timelock)
    // -------------------------------------------------------------------------

    /// @notice Queue a batch of claims from buyer escrows into timelocked seller claims.
    function settleBatch(ClaimInput[] calldata claims) external nonReentrant whenNotPaused onlySettler {
        uint256 utcDay = block.timestamp / 1 days;
        uint256 dayTotal = dailyClaimed[utcDay];
        uint256 currentFeeBps = feeBps;

        for (uint256 i = 0; i < claims.length; i++) {
            ClaimInput calldata c = claims[i];
            if (c.amount == 0) revert ZeroAmount();
            if (!sellerRegistered[c.seller]) revert SellerNotRegistered();

            bytes32 claimKey = keccak256(abi.encodePacked(c.buyer, c.seller, c.batchId));
            if (usedClaimKey[claimKey]) revert DuplicateClaim();
            usedClaimKey[claimKey] = true;

            BuyerAccount storage acct = buyers[c.buyer];
            if (block.timestamp > acct.allowanceExpiry) revert AllowanceExpired();
            if (acct.allowanceSpent + c.amount > acct.allowanceCap) revert AllowanceExceeded();
            if (acct.balance < c.amount) revert InsufficientBalance();

            dayTotal += c.amount;
            if (dayTotal > dailyClaimCap) revert DailyCapExceeded();

            acct.balance -= c.amount;
            acct.allowanceSpent += c.amount;

            uint256 fee = (c.amount * currentFeeBps) / BPS_DENOMINATOR;
            uint256 sellerNet = c.amount - fee;
            uint64 lockDuration = sellerProbation[c.seller] ? probationSellerTimelock : defaultSellerTimelock;
            uint64 releaseAt = uint64(block.timestamp) + lockDuration;

            uint256 claimId = nextClaimId++;
            pendingClaims[claimId] = PendingClaim({
                buyer: c.buyer,
                seller: c.seller,
                sellerNet: sellerNet,
                fee: fee,
                releaseAt: releaseAt,
                finalized: false,
                cancelled: false
            });

            emit ClaimQueued(claimId, c.buyer, c.seller, c.batchId, sellerNet, fee, releaseAt);
        }

        dailyClaimed[utcDay] = dayTotal;
    }

    /// @notice Release matured pending claims into withdrawable balances.
    function releaseClaims(uint256[] calldata claimIds) external nonReentrant {
        for (uint256 i = 0; i < claimIds.length; i++) {
            uint256 claimId = claimIds[i];
            PendingClaim storage pc = pendingClaims[claimId];
            if (pc.buyer == address(0)) revert ClaimNotFound();
            if (pc.finalized || pc.cancelled) revert ClaimAlreadyHandled();
            if (block.timestamp < pc.releaseAt) revert ClaimLocked();

            pc.finalized = true;
            sellerWithdrawable[pc.seller] += pc.sellerNet;
            treasuryWithdrawable += pc.fee;

            emit ClaimReleased(claimId, pc.seller, pc.sellerNet, pc.fee);
        }
    }

    /// @notice Withdraw matured seller earnings directly to seller wallet.
    function withdrawSeller() external nonReentrant {
        uint256 amount = sellerWithdrawable[msg.sender];
        if (amount == 0) revert ZeroAmount();
        sellerWithdrawable[msg.sender] = 0;
        emit SellerWithdrawn(msg.sender, amount);
        _safeTransfer(msg.sender, amount);
    }

    /// @notice Withdraw matured platform fees to immutable treasury address.
    function withdrawTreasury() external nonReentrant {
        uint256 amount = treasuryWithdrawable;
        if (amount == 0) revert ZeroAmount();
        treasuryWithdrawable = 0;
        emit TreasuryWithdrawn(treasury, amount);
        _safeTransfer(treasury, amount);
    }

    // -------------------------------------------------------------------------
    // Guardian / Emergency Functions
    // -------------------------------------------------------------------------

    function pause() external onlyGuardianOrOwner {
        paused = true;
        emit Paused(true);
    }

    function unpause() external onlyOwner {
        paused = false;
        emit Paused(false);
    }

    /// @notice Cancel a pending claim during its timelock window and refund 100% to buyer escrow.
    function cancelPendingClaim(uint256 claimId) external onlyGuardianOrOwner {
        PendingClaim storage pc = pendingClaims[claimId];
        if (pc.buyer == address(0)) revert ClaimNotFound();
        if (pc.finalized || pc.cancelled) revert ClaimAlreadyHandled();

        pc.cancelled = true;
        uint256 refundAmount = pc.sellerNet + pc.fee;
        buyers[pc.buyer].balance += refundAmount;

        emit ClaimCancelled(claimId, pc.buyer, pc.seller, refundAmount);
    }

    // -------------------------------------------------------------------------
    // Owner Governance Functions (Multisig)
    // -------------------------------------------------------------------------

    function setSellerStatus(address seller, bool registered, bool probation) external onlyOwner {
        if (seller == address(0)) revert ZeroAddress();
        sellerRegistered[seller] = registered;
        sellerProbation[seller] = probation;
        emit SellerStatusUpdated(seller, registered, probation);
    }

    function setFeeBps(uint256 newFeeBps) external onlyOwner {
        if (newFeeBps > MAX_FEE_BPS) revert FeeTooHigh();
        feeBps = newFeeBps;
        emit FeeUpdated(newFeeBps);
    }

    function setDailyClaimCap(uint256 newCap) external onlyOwner {
        dailyClaimCap = newCap;
        emit DailyClaimCapUpdated(newCap);
    }

    function setDelays(uint64 _defaultSellerTimelock, uint64 _probationSellerTimelock, uint64 _buyerExitDelay) external onlyOwner {
        if (
            _defaultSellerTimelock > MAX_SELLER_TIMELOCK ||
            _probationSellerTimelock > MAX_SELLER_TIMELOCK ||
            _buyerExitDelay > MAX_BUYER_EXIT_DELAY
        ) revert DelayTooLong();
        defaultSellerTimelock = _defaultSellerTimelock;
        probationSellerTimelock = _probationSellerTimelock;
        buyerExitDelay = _buyerExitDelay;
        emit DelaysUpdated(_defaultSellerTimelock, _probationSellerTimelock, _buyerExitDelay);
    }

    function setRoles(address _settler, address _guardian) external onlyOwner {
        if (_settler == address(0) || _guardian == address(0)) revert ZeroAddress();
        settler = _settler;
        guardian = _guardian;
        emit RolesUpdated(_settler, _guardian);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert Unauthorized();
        address prev = owner;
        owner = pendingOwner;
        pendingOwner = address(0);
        emit OwnershipTransferred(prev, owner);
    }

    // -------------------------------------------------------------------------
    // Internal Helpers
    // -------------------------------------------------------------------------

    function _creditDeposit(
        address buyer,
        uint256 amount,
        uint256 allowanceCap,
        uint64 allowanceExpiry,
        bool gasless
    ) internal {
        if (allowanceCap > 0 && allowanceExpiry <= block.timestamp) revert InvalidAllowance();
        BuyerAccount storage acct = buyers[buyer];
        acct.balance += amount;
        if (allowanceCap > 0) {
            acct.allowanceCap = allowanceCap;
            acct.allowanceSpent = 0;
            acct.allowanceExpiry = allowanceExpiry;
        }
        emit Deposited(buyer, amount, acct.allowanceCap, acct.allowanceExpiry, gasless);
    }

    function _safeTransfer(address to, uint256 value) internal {
        (bool ok, bytes memory data) = address(usdc).call(
            abi.encodeWithSelector(IERC20EIP3009.transfer.selector, to, value)
        );
        if (!ok || (data.length != 0 && !abi.decode(data, (bool)))) revert TransferFailed();
    }

    function _safeTransferFrom(address from, address to, uint256 value) internal {
        (bool ok, bytes memory data) = address(usdc).call(
            abi.encodeWithSelector(IERC20EIP3009.transferFrom.selector, from, to, value)
        );
        if (!ok || (data.length != 0 && !abi.decode(data, (bool)))) revert TransferFailed();
    }
}
