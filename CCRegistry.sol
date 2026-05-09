// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice CC 注册表。链上存 keccak256(cc),原文链下保管。
contract CCRegistry {
    address public owner;

    mapping(bytes32 => address) public ccOwner;   // ccHash => referrer
    mapping(bytes32 => bool)    public ccBanned;

    event CCRegistered(bytes32 indexed cc, address indexed referrer);
    event CCBanned(bytes32 indexed cc);
    event OwnerChanged(address indexed prev, address indexed next);

    error NotOwner();
    error AlreadyExists();
    error ZeroReferrer();

    constructor() { owner = msg.sender; }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    function transferOwnership(address next) external onlyOwner {
        emit OwnerChanged(owner, next);
        owner = next;
    }

    function registerCC(bytes32 cc, address referrer) external onlyOwner {
        if (ccOwner[cc] != address(0)) revert AlreadyExists();
        if (referrer == address(0)) revert ZeroReferrer();
        ccOwner[cc] = referrer;
        emit CCRegistered(cc, referrer);
    }

    function registerBatch(bytes32[] calldata ccs, address[] calldata refs) external onlyOwner {
        require(ccs.length == refs.length, "length");
        for (uint256 i; i < ccs.length; ++i) {
            if (ccOwner[ccs[i]] != address(0)) continue;
            if (refs[i] == address(0)) continue;
            ccOwner[ccs[i]] = refs[i];
            emit CCRegistered(ccs[i], refs[i]);
        }
    }

    function banCC(bytes32 cc) external onlyOwner {
        ccBanned[cc] = true;
        emit CCBanned(cc);
    }

    function isValid(bytes32 cc) external view returns (bool) {
        return ccOwner[cc] != address(0) && !ccBanned[cc];
    }

    function referrerOf(bytes32 cc) external view returns (address) {
        if (ccBanned[cc]) return address(0);
        return ccOwner[cc];
    }
}
