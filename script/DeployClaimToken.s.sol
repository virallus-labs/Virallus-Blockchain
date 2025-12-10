// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/ClaimToken.sol";

contract DeployClaimToken is Script {
    function run() external {
        // پرایوت‌کی دیپلویر (از .env)
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");

        // پارامترهای کانترکت
        address owner = vm.envAddress("CLAIM_OWNER");
        address signer = vm.envAddress("CLAIM_SIGNER");
        address rewardToken = vm.envAddress("CLAIM_REWARD_TOKEN");

        vm.startBroadcast(deployerPrivateKey);

        ClaimToken claim = new ClaimToken(
            owner,        // _owner
            signer,       // _signer
            rewardToken   // _token (reward token)
        );

        vm.stopBroadcast();

        console2.log("ClaimToken deployed at:", address(claim));
        console2.log("Owner:", owner);
        console2.log("Signer:", signer);
        console2.log("Reward token:", rewardToken);
    }
}

//  forge script script/DeployClaimToken.s.sol:DeployClaimToken \                     
//   --rpc-url $BASE_SEPOLIA_RPC_URL \
//   --broadcast \
//   --skip-simulation \
//   --verify \
//   -vvvv 