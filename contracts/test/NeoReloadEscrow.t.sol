// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {NeoReloadEscrow} from "../src/NeoReloadEscrow.sol";
import {IERC20EIP3009} from "../src/interfaces/IERC20EIP3009.sol";

contract MockUSDC is IERC20EIP3009 {
    mapping(address => uint256) public override balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    mapping(address => mapping(bytes32 => bool)) public authorizationUsed;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 value) external returns (bool) {
        allowance[msg.sender][spender] = value;
        return true;
    }

    function transfer(address to, uint256 value) external override returns (bool) {
        require(balanceOf[msg.sender] >= value, "bal");
        balanceOf[msg.sender] -= value;
        balanceOf[to] += value;
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external override returns (bool) {
        require(balanceOf[from] >= value, "bal");
        require(allowance[from][msg.sender] >= value, "allow");
        allowance[from][msg.sender] -= value;
        balanceOf[from] -= value;
        balanceOf[to] += value;
        return true;
    }

    function transferWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8,
        bytes32,
        bytes32
    ) external override {
        require(block.timestamp > validAfter && block.timestamp < validBefore, "time");
        require(!authorizationUsed[from][nonce], "used");
        require(balanceOf[from] >= value, "bal");
        authorizationUsed[from][nonce] = true;
        balanceOf[from] -= value;
        balanceOf[to] += value;
    }
}

interface Vm {
    function warp(uint256) external;
    function prank(address) external;
    function startPrank(address) external;
    function stopPrank() external;
    function expectRevert(bytes4) external;
}

contract NeoReloadEscrowTest {
    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    MockUSDC usdc;
    NeoReloadEscrow escrow;

    address owner = address(0xA1);
    address treasury = address(0xA2);
    address settler = address(0xA3);
    address guardian = address(0xA4);
    address buyer = address(0xB1);
    address seller = address(0xC1);

    uint256 constant ONE_USDC = 1_000_000;

    function setUp() public {
        usdc = new MockUSDC();
        escrow = new NeoReloadEscrow(address(usdc), treasury, owner, settler, guardian, 500 * ONE_USDC);
        vm.prank(owner);
        escrow.setSellerStatus(seller, true, false);
        usdc.mint(buyer, 100 * ONE_USDC);
    }

    function _depositBuyer(uint256 amt, uint256 cap, uint64 exp) internal {
        vm.startPrank(buyer);
        usdc.approve(address(escrow), amt);
        escrow.deposit(amt, cap, exp);
        vm.stopPrank();
    }

    function testDepositAndBatchSettleOnePercentFee() public {
        _depositBuyer(20 * ONE_USDC, 10 * ONE_USDC, uint64(block.timestamp + 30 days));

        NeoReloadEscrow.ClaimInput[] memory claims = new NeoReloadEscrow.ClaimInput[](1);
        claims[0] = NeoReloadEscrow.ClaimInput({
            buyer: buyer,
            seller: seller,
            amount: 10 * ONE_USDC,
            batchId: keccak256("batch-1")
        });

        vm.prank(settler);
        escrow.settleBatch(claims);

        uint256[] memory ids = new uint256[](1);
        ids[0] = 1;
        // Locked during 24h timelock
        vm.expectRevert(NeoReloadEscrow.ClaimLocked.selector);
        escrow.releaseClaims(ids);

        vm.warp(block.timestamp + 24 hours);
        escrow.releaseClaims(ids);

        // 99% to seller, 1% to treasury
        require(escrow.sellerWithdrawable(seller) == 9_900_000, "seller 99%");
        require(escrow.treasuryWithdrawable() == 100_000, "treasury 1%");

        vm.prank(seller);
        escrow.withdrawSeller();
        require(usdc.balanceOf(seller) == 9_900_000, "seller paid");

        escrow.withdrawTreasury();
        require(usdc.balanceOf(treasury) == 100_000, "treasury paid");
    }

    function testGuardianCanCancelFraudulentClaim() public {
        _depositBuyer(10 * ONE_USDC, 10 * ONE_USDC, uint64(block.timestamp + 30 days));
        NeoReloadEscrow.ClaimInput[] memory claims = new NeoReloadEscrow.ClaimInput[](1);
        claims[0] = NeoReloadEscrow.ClaimInput(buyer, seller, 5 * ONE_USDC, keccak256("b2"));
        vm.prank(settler);
        escrow.settleBatch(claims);

        vm.prank(guardian);
        escrow.cancelPendingClaim(1);

        (uint256 bal,,,,,) = escrow.buyers(buyer);
        require(bal == 10 * ONE_USDC, "full refund");
    }

    function testUnilateralBuyerWithdraw() public {
        _depositBuyer(10 * ONE_USDC, 10 * ONE_USDC, uint64(block.timestamp + 30 days));
        vm.prank(buyer);
        escrow.requestWithdraw(6 * ONE_USDC);

        vm.prank(buyer);
        vm.expectRevert(NeoReloadEscrow.ExitNotReady.selector);
        escrow.finalizeWithdraw();

        vm.warp(block.timestamp + 24 hours);
        vm.prank(buyer);
        escrow.finalizeWithdraw();
        require(usdc.balanceOf(buyer) == 96 * ONE_USDC, "buyer exited");
    }

    function testFeeHardCapAndDailyCap() public {
        vm.prank(owner);
        vm.expectRevert(NeoReloadEscrow.FeeTooHigh.selector);
        escrow.setFeeBps(301);

        usdc.mint(buyer, 1000 * ONE_USDC);
        _depositBuyer(600 * ONE_USDC, 600 * ONE_USDC, uint64(block.timestamp + 30 days));
        NeoReloadEscrow.ClaimInput[] memory claims = new NeoReloadEscrow.ClaimInput[](1);
        claims[0] = NeoReloadEscrow.ClaimInput(buyer, seller, 501 * ONE_USDC, keccak256("overcap"));
        vm.prank(settler);
        vm.expectRevert(NeoReloadEscrow.DailyCapExceeded.selector);
        escrow.settleBatch(claims);
    }

    function testDuplicateClaimReverts() public {
        _depositBuyer(10 * ONE_USDC, 10 * ONE_USDC, uint64(block.timestamp + 30 days));
        NeoReloadEscrow.ClaimInput[] memory claims = new NeoReloadEscrow.ClaimInput[](1);
        claims[0] = NeoReloadEscrow.ClaimInput(buyer, seller, 1 * ONE_USDC, keccak256("dup"));
        vm.prank(settler);
        escrow.settleBatch(claims);
        vm.prank(settler);
        vm.expectRevert(NeoReloadEscrow.DuplicateClaim.selector);
        escrow.settleBatch(claims);
    }
}
