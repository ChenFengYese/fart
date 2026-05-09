// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice 7702+relayer mint 闸。
/// CC 校验在 relayer 链下做,链上只确认 tx.origin == RELAYER 和 7702 委托哈希匹配。
contract MyToken is ERC20 {
    address public immutable MINT_DELEGATE;
    address public immutable RELAYER;
    address public immutable TEAM;
    address public immutable LP_SEED;

    bytes32 public immutable EXPECTED_DELEGATION_HASH;

    uint256 public constant MINT_AMOUNT     = 10_000_000 ether;
    uint256 public constant MAX_TOTAL_MINTS = 21_000;
    uint256 public constant MAX_PER_WALLET  = 10;
    uint256 public constant LP_RESERVE      = 210_000_000_000 ether;
    uint256 public constant TEAM_AMOUNT     = 690_000_000 ether;

    uint256 public totalMints;
    mapping(address => uint256) public mintsOf;

    error NotViaRelayer();
    error NotDelegated();
    error MintCapReached();
    error WalletCapReached();

    constructor(
        address mintDelegate_,
        address relayer_,
        address team_,
        address lpSeed_
    ) ERC20("MyToken", "MTK") {
        require(mintDelegate_ != address(0), "zero delegate");
        require(relayer_ != address(0), "zero relayer");
        require(team_ != address(0), "zero team");
        require(lpSeed_ != address(0), "zero lpSeed");

        MINT_DELEGATE = mintDelegate_;
        RELAYER = relayer_;
        TEAM = team_;
        LP_SEED = lpSeed_;

        EXPECTED_DELEGATION_HASH =
            keccak256(abi.encodePacked(bytes3(0xef0100), bytes20(mintDelegate_)));

        _mint(team_, TEAM_AMOUNT);
        _mint(lpSeed_, LP_RESERVE);
    }

    function mint() external {
        if (tx.origin != RELAYER) revert NotViaRelayer();
        if (msg.sender.codehash != EXPECTED_DELEGATION_HASH) revert NotDelegated();

        uint256 mt = totalMints;
        uint256 mu = mintsOf[msg.sender];
        if (mt >= MAX_TOTAL_MINTS) revert MintCapReached();
        if (mu >= MAX_PER_WALLET) revert WalletCapReached();

        unchecked {
            totalMints = mt + 1;
            mintsOf[msg.sender] = mu + 1;
        }
        _mint(msg.sender, MINT_AMOUNT);
    }

    function remaining() external view returns (uint256) {
        return MAX_TOTAL_MINTS - totalMints;
    }

    function quota(address account) external view returns (uint256) {
        uint256 used = mintsOf[account];
        if (used >= MAX_PER_WALLET) return 0;
        return MAX_PER_WALLET - used;
    }
}
