// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice EIP-7702 委托目标的"标签"合约。
/// 不会被实际调用,只用作 keccak256(0xef0100 || addr) 的身份标识。
contract MintDelegate {
    fallback() external payable {}
    receive() external payable {}
}
