// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title NeoReloadToken (DRAFT - NOT DEPLOYED ON MAINNET)
/// @notice Fixed-supply ERC-20 protocol token design for NeoReload ($NEORL).
/// @dev Strictly NO mint(), NO transfer tax, NO blacklist, NO owner privileges.
///      Must NOT be deployed to mainnet before traction, third-party audits,
///      Safe multisig governance, and legal clearance.
contract NeoReloadToken {
    string public constant name = "NeoReload";
    string public constant symbol = "NEORL";
    uint8 public constant decimals = 18;
    uint256 public constant totalSupply = 1_000_000_000 ether;

    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    error ZeroAddress();
    error InsufficientBalance();
    error InsufficientAllowance();

    constructor(address initialDistributor) {
        if (initialDistributor == address(0)) revert ZeroAddress();
        balanceOf[initialDistributor] = totalSupply;
        emit Transfer(address(0), initialDistributor, totalSupply);
    }

    function transfer(address to, uint256 value) external returns (bool) {
        _transfer(msg.sender, to, value);
        return true;
    }

    function approve(address spender, uint256 value) external returns (bool) {
        if (spender == address(0)) revert ZeroAddress();
        allowance[msg.sender][spender] = value;
        emit Approval(msg.sender, spender, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < value) revert InsufficientAllowance();
            unchecked { allowance[from][msg.sender] = allowed - value; }
        }
        _transfer(from, to, value);
        return true;
    }

    function _transfer(address from, address to, uint256 value) internal {
        if (to == address(0)) revert ZeroAddress();
        uint256 bal = balanceOf[from];
        if (bal < value) revert InsufficientBalance();
        unchecked {
            balanceOf[from] = bal - value;
            balanceOf[to] += value;
        }
        emit Transfer(from, to, value);
    }
}
