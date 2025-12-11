// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/Virallus.sol"; // اگر اسم فایل/مسیر فرق دارد، همین‌جا اصلاح کن

contract DeployVirallus is Script {
    function run() external {
        // 1) پرایوت‌کی را از .env می‌خوانیم
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");

        // 2) شروع برادکست (هر تراکنش از این به بعد با این PK امضا می‌شود)
        vm.startBroadcast(deployerPrivateKey);

        // 3) پارامترهای کانستراکتور
        string memory name = "Virallus";
        string memory symbol = "VRL";
        string memory unrevealedURI = "https://emerald-cheerful-quelea-25.mypinata.cloud/ipfs/bafkreignswy7yv6bl4apzo63gjg4lsmxp6cbj373f4edt3fcjhwjn7tu4i"; // اینو با unrevealed واقعی‌ت عوض کن

        // اگر توکن پرداخت 6 دسی‌ماله (مثل USDC/USDT تستی):
        uint256 initialPrice = 250 * 10**6; // 250 دلار

        // ⚠️ این چهارتا آدرس رو برای BASE SEPOLIA واقعی ست کن
        address usdtAddress      = 0xfde4C96c8593536E31F229EA8f37b2ADa2699bb2; // آدرس توکن پرداخت روی Base Sepolia (یا Mock که خودت دپلوی کردی)
        address receiverContract = 0x0000000000000000000000000000000000000002; // ClaimToken.sol ولت/کانترکت خزانه
        address receiverAddress  = 0xDF02bd9bf782d686a8521F90CBB7E1E03f291644; // ولت تیم/اسپلیت دوم
        address royaltyReceiver  = 0xDF02bd9bf782d686a8521F90CBB7E1E03f291644; // ولت دریافت‌کننده رویالتی
        address ownerAddress    = 0xDF02bd9bf782d686a8521F90CBB7E1E03f291644; // آدرس مالک اولیه (معمولاً صاحب پروژه)
        address adminAddress    = 0x8eaD545024E79a81C825a8202a536C2F04AE6967; // آدرس ادمین (معمولاً خودت)

        uint96 royaltyBps = 500; // 5% royalty

        // 4) دپلوی قرارداد
        Virallus virallus = new Virallus(
            name,
            symbol,
            unrevealedURI,
            initialPrice,
            usdtAddress,
            receiverContract,
            receiverAddress,
            royaltyReceiver,
            ownerAddress,
            adminAddress,
            royaltyBps
        );

        console.log("Virallus deployed at:", address(virallus));

        // 5) پایان برادکست
        vm.stopBroadcast();
    }
}

/**
 forge script script/DeployVirallus.s.sol:DeployVirallus \                     
--rpc-url $BASE_MAINNET_RPC_URL \
--broadcast \
--skip-simulation \
--verify \
-vvvv
 */

// forge script script/DeployVirallus.s.sol:DeployVirallus \
//   --rpc-url "$BASE_SEPOLIA_RPC_URL" \
