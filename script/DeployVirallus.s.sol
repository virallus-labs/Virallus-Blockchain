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
        address usdtAddress      = 0xd4af481b91bBE541AB55271200230fCAC6DCD081; // آدرس توکن پرداخت روی Base Sepolia (یا Mock که خودت دپلوی کردی)
        address receiverContract = 0x4eB5d4421BE1da6c153da6f989c475F79E09b46e; // ولت/کانترکت خزانه
        address receiverAddress  = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5; // ولت تیم/اسپلیت دوم
        address royaltyReceiver  = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5;
        address ownerAddress    = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5; // آدرس مالک اولیه (معمولاً خودت)
        address adminAddress    = 0xdFF1824bE88e9b916869Fc05D2156F54be2a5b35; // آدرس ادمین (معمولاً خودت)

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
forge script script/DeployVirallus.s.sol:DeployVirallus \--rpc-url "$BASE_SEPOLIA_RPC_URL" \--broadcast \--skip-simulation \--verify \-vvvv
 */
