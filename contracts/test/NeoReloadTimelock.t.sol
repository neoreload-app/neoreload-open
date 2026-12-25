// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {NeoReloadTimelock} from "../src/NeoReloadTimelock.sol";

interface VmTL {
    function warp(uint256) external;
    function prank(address) external;
    function expectRevert(bytes4) external;
}

contract DummyTarget {
    uint256 public value;
    address public owner;

    constructor(address _owner) { owner = _owner; }

    function setValue(uint256 v) external {
        require(msg.sender == owner, "not owner");
        value = v;
    }
}

contract NeoReloadTimelockTest {
    VmTL constant vm = VmTL(address(uint160(uint256(keccak256("hevm cheat code")))));

    address constant ADMIN = address(0xA11CE);
    address constant ATTACKER = address(0xBAD);
    address constant SAFE = address(0x5AFE);

    NeoReloadTimelock timelock;
    DummyTarget target;

    function setUp() public {
        timelock = new NeoReloadTimelock(ADMIN, 48 hours);
        target = new DummyTarget(address(timelock));
    }

    function testQueueWaitExecute() public {
        bytes memory data = abi.encodeWithSelector(DummyTarget.setValue.selector, 777);
        bytes32 salt = keccak256("op1");

        vm.prank(ATTACKER);
        vm.expectRevert(NeoReloadTimelock.Unauthorized.selector);
        timelock.queue(address(target), 0, data, salt);

        vm.prank(ADMIN);
        bytes32 txId = timelock.queue(address(target), 0, data, salt);
        require(timelock.queuedAt(txId) == block.timestamp + 48 hours, "wrong eta");

        // Early execution must revert
        vm.warp(block.timestamp + 47 hours);
        vm.prank(ADMIN);
        vm.expectRevert(NeoReloadTimelock.TimelockNotReady.selector);
        timelock.execute(address(target), 0, data, salt);

        // Execute after 48h
        vm.warp(block.timestamp + 1 hours + 1);
        vm.prank(ADMIN);
        timelock.execute(address(target), 0, data, salt);
        require(target.value() == 777, "value not updated");
    }

    function testCancelAndSelfOnlyAdminUpdate() public {
        bytes memory data = abi.encodeWithSelector(DummyTarget.setValue.selector, 999);
        bytes32 salt = keccak256("op2");

        vm.prank(ADMIN);
        bytes32 txId = timelock.queue(address(target), 0, data, salt);
        vm.prank(ADMIN);
        timelock.cancel(txId);
        require(timelock.queuedAt(txId) == 0, "cancel failed");

        // Direct setAdmin must revert (onlySelf)
        vm.prank(ADMIN);
        vm.expectRevert(NeoReloadTimelock.Unauthorized.selector);
        timelock.setAdmin(SAFE);

        // Admin migration through 48h timelock succeeds
        bytes memory migrateData = abi.encodeWithSelector(NeoReloadTimelock.setAdmin.selector, SAFE);
        bytes32 msalt = keccak256("migrate");
        vm.prank(ADMIN);
        timelock.queue(address(timelock), 0, migrateData, msalt);
        vm.warp(block.timestamp + 48 hours + 1);
        vm.prank(ADMIN);
        timelock.execute(address(timelock), 0, migrateData, msalt);
        require(timelock.admin() == SAFE, "admin migration failed");
    }

    function testExpiredOperationReverts() public {
        bytes memory data = abi.encodeWithSelector(DummyTarget.setValue.selector, 123);
        bytes32 salt = keccak256("op3");

        vm.prank(ADMIN);
        timelock.queue(address(target), 0, data, salt);

        vm.warp(block.timestamp + 48 hours + 14 days + 1);
        vm.prank(ADMIN);
        vm.expectRevert(NeoReloadTimelock.TimelockExpired.selector);
        timelock.execute(address(target), 0, data, salt);
    }
}
