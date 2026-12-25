// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {NeoReloadToken} from "../src/draft/NeoReloadToken.sol";
import {NeoReloadVesting} from "../src/draft/NeoReloadVesting.sol";
import {NeoReloadSellerStaking} from "../src/draft/NeoReloadSellerStaking.sol";

interface VmSuite {
    function warp(uint256) external;
    function prank(address) external;
    function expectRevert(bytes4) external;
}

contract NeoReloadTokenSuiteTest {
    VmSuite constant vm = VmSuite(address(uint160(uint256(keccak256("hevm cheat code")))));

    address constant DISTRIBUTOR = address(0x1001);
    address constant TEAM = address(0x2002);
    address constant SELLER = address(0x3003);
    address constant GUARDIAN = address(0x4004);
    address constant TREASURY = address(0x5005);

    NeoReloadToken token;
    NeoReloadVesting vesting;
    NeoReloadSellerStaking staking;

    function setUp() public {
        token = new NeoReloadToken(DISTRIBUTOR);
        vesting = new NeoReloadVesting(
            address(token),
            TEAM,
            uint64(block.timestamp),
            365 days,
            1095 days
        );
        staking = new NeoReloadSellerStaking(address(token), TREASURY, GUARDIAN);
    }

    function testFixedSupplyAndTransfers() public {
        require(token.totalSupply() == 1_000_000_000 ether, "wrong supply");
        require(token.balanceOf(DISTRIBUTOR) == 1_000_000_000 ether, "wrong distributor bal");

        vm.prank(DISTRIBUTOR);
        token.transfer(SELLER, 10_000 ether);
        require(token.balanceOf(SELLER) == 10_000 ether, "transfer failed");
    }

    function testVestingCliffAndLinearUnlock() public {
        vm.prank(DISTRIBUTOR);
        token.transfer(address(vesting), 200_000_000 ether);

        // Before cliff: 0 releasable
        vm.warp(block.timestamp + 364 days);
        require(vesting.releasable() == 0, "should be 0 before cliff");
        vm.expectRevert(NeoReloadVesting.NothingToRelease.selector);
        vesting.release();

        // Exactly halfway through 36-month linear period (12m + 18m)
        vm.warp(block.timestamp + 1 days + 547 days + 12 hours);
        uint256 half = vesting.releasable();
        require(half >= 99_900_000 ether && half <= 100_100_000 ether, "half vest mismatch");
        vesting.release();
        require(token.balanceOf(TEAM) == half, "team bal mismatch");

        // After full 48 months
        vm.warp(block.timestamp + 600 days);
        vesting.release();
        require(token.balanceOf(TEAM) == 200_000_000 ether, "full vest mismatch");
    }

    function testSellerStakingTimelockAndSlash() public {
        vm.prank(DISTRIBUTOR);
        token.transfer(SELLER, 50_000 ether);

        vm.prank(SELLER);
        token.approve(address(staking), 50_000 ether);
        vm.prank(SELLER);
        staking.stake(50_000 ether);

        vm.prank(SELLER);
        staking.requestUnstake(20_000 ether);

        // Locked before 7 days
        vm.prank(SELLER);
        vm.expectRevert(NeoReloadSellerStaking.StillLocked.selector);
        staking.finalizeUnstake();

        // Unauthorized slash rejected
        vm.prank(SELLER);
        vm.expectRevert(NeoReloadSellerStaking.Unauthorized.selector);
        staking.slash(SELLER, 10_000 ether, TREASURY, "fake");

        // Guardian slashes 15,000 from unbonding (leaves 5,000 unbonding + 30,000 active)
        vm.prank(GUARDIAN);
        staking.slash(SELLER, 15_000 ether, TREASURY, "downgrade_proven");
        require(token.balanceOf(TREASURY) == 15_000 ether, "slash payout failed");

        // After 7 days seller can finalize remaining 5,000
        vm.warp(block.timestamp + 7 days + 1);
        vm.prank(SELLER);
        staking.finalizeUnstake();
        require(token.balanceOf(SELLER) == 5_000 ether, "finalize mismatch");
    }
}
