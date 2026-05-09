// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseHook} from "v4-periphery/src/utils/BaseHook.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary, toBeforeSwapDelta} from "v4-core/src/types/BeforeSwapDelta.sol";

interface ICCRegistry {
    function isValid(bytes32) external view returns (bool);
    function referrerOf(bytes32) external view returns (address);
}

/// @notice Discount Hook(双轨费率)
/// 池子 0.3% LP fee。hook 在 beforeSwap 额外抽:
///   有 CC → 0.7%(总 1%)
///   无 CC → 4.7%(总 5%)
/// 有 CC 时 50% 给 referrer,50% 给 TREASURY;无 CC 时 100% 给 TREASURY。
/// 提取走 FeeClaimer。
contract CCDiscountHook is BaseHook {
    using CurrencyLibrary for Currency;

    ICCRegistry public immutable registry;
    address public immutable TREASURY;
    address public claimer;
    address public owner;

    uint24 public constant CC_FEE_BPS    = 70;
    uint24 public constant NO_CC_FEE_BPS = 470;
    uint24 public constant BPS_DENOM     = 10_000;
    uint24 public constant POOL_LP_FEE   = 3000;  // 1e-6 单位

    mapping(Currency => uint256) public accruedTreasury;
    mapping(address => mapping(Currency => uint256)) public accruedReferrer;

    event FeeCharged(address indexed user, Currency indexed currency, uint256 amount,
                     bool hasCC, address referrer);
    event ClaimerSet(address indexed claimer);

    error NotOwner();
    error NotClaimer();
    error AlreadySet();
    error InsufficientAccrued();

    constructor(IPoolManager _pm, address _registry, address _treasury) BaseHook(_pm) {
        require(_registry != address(0));
        require(_treasury != address(0));
        registry = ICCRegistry(_registry);
        TREASURY = _treasury;
        owner = msg.sender;
    }

    function setClaimer(address _claimer) external {
        if (msg.sender != owner) revert NotOwner();
        if (claimer != address(0)) revert AlreadySet();
        claimer = _claimer;
        emit ClaimerSet(_claimer);
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: false,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    function _beforeSwap(
        address,
        PoolKey calldata key,
        SwapParams calldata params,
        bytes calldata hookData
    ) internal override returns (bytes4, BeforeSwapDelta, uint24) {
        // exactOutput 不接管,直接走池子 0.3%
        if (params.amountSpecified >= 0) {
            return (BaseHook.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, POOL_LP_FEE);
        }

        bool hasCC = false;
        address referrer = address(0);
        if (hookData.length >= 32) {
            bytes32 cc = abi.decode(hookData, (bytes32));
            referrer = registry.referrerOf(cc);
            hasCC = (referrer != address(0));
        }

        uint256 inputAmount = uint256(-params.amountSpecified);
        uint24 feeBps = hasCC ? CC_FEE_BPS : NO_CC_FEE_BPS;
        uint256 hookFee = (inputAmount * feeBps) / BPS_DENOM;

        if (hookFee == 0) {
            return (BaseHook.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, POOL_LP_FEE);
        }

        Currency inputCurrency = params.zeroForOne ? key.currency0 : key.currency1;

        poolManager.mint(address(this), inputCurrency.toId(), hookFee);

        if (hasCC) {
            uint256 refShare = hookFee / 2;
            accruedReferrer[referrer][inputCurrency] += refShare;
            accruedTreasury[inputCurrency] += (hookFee - refShare);
        } else {
            accruedTreasury[inputCurrency] += hookFee;
        }

        emit FeeCharged(tx.origin, inputCurrency, hookFee, hasCC, referrer);

        BeforeSwapDelta delta = toBeforeSwapDelta(int128(uint128(hookFee)), 0);
        return (BaseHook.beforeSwap.selector, delta, POOL_LP_FEE);
    }

    // ============== 仅 FeeClaimer 调用 ==============

    function claimReferrerFromCallback(address referrer, Currency currency, uint256 amount) external {
        if (msg.sender != claimer) revert NotClaimer();
        if (accruedReferrer[referrer][currency] < amount) revert InsufficientAccrued();
        accruedReferrer[referrer][currency] -= amount;
        poolManager.burn(address(this), currency.toId(), amount);
        poolManager.take(currency, referrer, amount);
    }

    function claimTreasuryFromCallback(Currency currency, uint256 amount) external {
        if (msg.sender != claimer) revert NotClaimer();
        if (accruedTreasury[currency] < amount) revert InsufficientAccrued();
        accruedTreasury[currency] -= amount;
        poolManager.burn(address(this), currency.toId(), amount);
        poolManager.take(currency, TREASURY, amount);
    }
}
