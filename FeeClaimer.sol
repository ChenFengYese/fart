// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";

interface ICCDiscountHook {
    function accruedReferrer(address, Currency) external view returns (uint256);
    function accruedTreasury(Currency) external view returns (uint256);
    function claimReferrerFromCallback(address referrer, Currency currency, uint256 amount) external;
    function claimTreasuryFromCallback(Currency currency, uint256 amount) external;
}

/// @notice 提取费用的入口。referrer / treasury 走这里提,
/// 它会调 PoolManager.unlock,在 unlockCallback 里让 hook 把 6909 余额换成真实 token。
contract FeeClaimer is IUnlockCallback {
    using CurrencyLibrary for Currency;

    IPoolManager public immutable poolManager;
    ICCDiscountHook public immutable hook;

    error NotPoolManager();

    constructor(IPoolManager _pm, ICCDiscountHook _hook) {
        poolManager = _pm;
        hook = _hook;
    }

    /// @notice referrer 调这里
    function claimReferrer(Currency currency) external {
        uint256 amount = hook.accruedReferrer(msg.sender, currency);
        require(amount > 0, "nothing");
        bytes memory data = abi.encode(uint8(0), msg.sender, currency, amount);
        poolManager.unlock(data);
    }

    /// @notice treasury 调这里
    function claimTreasury(Currency currency) external {
        uint256 amount = hook.accruedTreasury(currency);
        require(amount > 0, "nothing");
        bytes memory data = abi.encode(uint8(1), msg.sender, currency, amount);
        poolManager.unlock(data);
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (uint8 kind, address recipient, Currency currency, uint256 amount) =
            abi.decode(data, (uint8, address, Currency, uint256));

        if (kind == 0) {
            hook.claimReferrerFromCallback(recipient, currency, amount);
        } else {
            hook.claimTreasuryFromCallback(currency, amount);
        }
        return "";
    }
}
