// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

// e2a312f62facc953543adc6f10aa89d82d1b9047a6f0823fa8686f4cb2a87127 // 
/*
  NFTCollection.sol - Size-optimized version
  - ERC721A (chiru-labs)
  - ERC2981 (OpenZeppelin)
  - Ownable, Pausable, ReentrancyGuard
  - USDT (ERC20) payment, forwarded to receiverContract + receiverAddress
  - Phased pricing (optional, per-phase cap)
  - Single DiscountEvent at a time
  - ownerMint always available
  - owner can mint leftover discounted tokens once, after event time
  - manual reveal (unrevealedURI until reveal)
  - token ids start at 0
*/

import {ERC721A} from "ERC721A/ERC721A.sol";

import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "openzeppelin-contracts/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "openzeppelin-contracts/contracts/utils/Pausable.sol";
import {ERC2981} from "openzeppelin-contracts/contracts/token/common/ERC2981.sol";

contract NFTCollection is
    ERC721A,
    ERC2981,
    Ownable,
    ReentrancyGuard,
    Pausable
{
    using SafeERC20 for IERC20;

    uint256 public constant MAX_SUPPLY = 10000;

    IERC20 public paymentToken;
    address public receiverContract;
    address public receiverAddress;

    string private baseURI;
    string private unrevealedURI;
    bool public revealed;

    struct Phase {
        uint256 price;
        uint256 cap;
        uint256 minted;
        bool exists;
    }

    mapping(uint256 => Phase) public phases;
    uint256 public activePhaseId;
    uint256 public globalPrice;

    struct DiscountEvent {
        bool exists;
        bool active;
        uint256 startTime;
        uint256 endTime;
        uint256 discountBps;
        uint256 cap;
        uint256 minted;
        bool leftoverMinted;
    }

    DiscountEvent public discountEvent;

    event PriceChanged(uint256 newPrice);
    event PhaseSet(uint256 phaseId, uint256 price, uint256 cap);
    event ActivePhaseChanged(uint256 phaseId);
    event BaseURIChanged(string newBaseURI);
    event UnrevealedURIChanged(string newURI);
    event Revealed();
    event DiscountEventCreated(uint256 startTime, uint256 endTime, uint256 discountBps, uint256 cap);
    event DiscountEventEnded(uint256 mintedDuringEvent, uint256 cap);
    event DiscountLeftoverMinted(uint256 leftover);
    event Minted(address indexed minter, uint256[] tokenIds, uint256 externalId);
    event OwnerMinted(address indexed owner, uint256 quantity);
    event ReceiverContractChanged(address indexed prevReceiver, address indexed newReceiver);
    event PaymentTokenChanged(address indexed prevToken, address indexed newToken);
    event WithdrawERC20(address indexed to, uint256 amount);
    event DefaultRoyaltySet(address indexed receiver, uint96 feeNumerator);
    event DefaultRoyaltyDeleted();

    constructor(
        string memory name_,
        string memory symbol_,
        string memory initialUnrevealedURI,
        uint256 initialPrice,
        address usdtAddress,
        address receiverContract_,
        address receiverAddress_,
        address royaltyReceiver,
        uint96 royaltyBps
    )
        ERC721A(name_, symbol_)
        Ownable(msg.sender)
    {
        unrevealedURI = initialUnrevealedURI;
        globalPrice = initialPrice;

        require(usdtAddress != address(0));
        paymentToken = IERC20(usdtAddress);

        require(receiverContract_ != address(0));
        receiverContract = receiverContract_;

        require(receiverAddress_ != address(0));
        receiverAddress = receiverAddress_;

        if (royaltyReceiver != address(0) && royaltyBps <= _feeDenominator()) {
            _setDefaultRoyalty(royaltyReceiver, royaltyBps);
            emit DefaultRoyaltySet(royaltyReceiver, royaltyBps);
        }
    }

    // ------------ INTERFACES ------------

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721A, ERC2981)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }

    // token ids start at 0
    function _startTokenId() internal pure override returns (uint256) {
        return 0;
    }

    // ------------ ACCESS MODIFIER ------------

    modifier onlyManagerOrOwner() {
        _onlyManagerOrOwner();
        _;
    }

    function _onlyManagerOrOwner() internal view {
        require(owner() == _msgSender());
    }

    // ------------ METADATA / REVEAL ------------

    function setBaseURI(string calldata newBaseURI) external onlyManagerOrOwner {
        baseURI = newBaseURI;
        emit BaseURIChanged(newBaseURI);
    }

    function setUnrevealedURI(string calldata newURI) external onlyManagerOrOwner {
        unrevealedURI = newURI;
        emit UnrevealedURIChanged(newURI);
    }

    function reveal() external onlyManagerOrOwner {
        require(!revealed);
        revealed = true;
        emit Revealed();
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        if (!_exists(tokenId)) revert URIQueryForNonexistentToken();
        if (!revealed) {
            return unrevealedURI;
        }
        return string(abi.encodePacked(baseURI, _toString(tokenId), ".json"));
    }

    // ------------ PHASES / PRICING ------------

    function setPhase(uint256 phaseId, uint256 price, uint256 cap) external onlyManagerOrOwner {
        require(cap > 0);
        phases[phaseId] = Phase({
            price: price,
            cap: cap,
            minted: 0,
            exists: true
        });
        emit PhaseSet(phaseId, price, cap);
    }

    function setActivePhase(uint256 phaseId) external onlyManagerOrOwner {
        require(phases[phaseId].exists);
        activePhaseId = phaseId;
        emit ActivePhaseChanged(phaseId);
    }

    function clearActivePhase() external onlyManagerOrOwner {
        activePhaseId = 0;
        emit ActivePhaseChanged(0);
    }

    function setGlobalPrice(uint256 price) external onlyManagerOrOwner {
        globalPrice = price;
        emit PriceChanged(price);
    }

    function _currentUnitPrice() internal view returns (uint256) {
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            return phases[activePhaseId].price;
        }
        return globalPrice;
    }

    // ------------ DISCOUNT EVENT ------------

    function createDiscountEvent(
        uint256 startTime,
        uint256 endTime,
        uint256 discountBps,
        uint256 cap
    ) external onlyManagerOrOwner whenNotPaused {
        require(startTime < endTime);
        require(discountBps > 0 && discountBps < _feeDenominator());
        require(cap > 0);
        require(totalSupply() + cap <= MAX_SUPPLY);

        if (discountEvent.exists) {
            require(
                !discountEvent.active || block.timestamp > discountEvent.endTime
            );
        }

        discountEvent = DiscountEvent({
            exists: true,
            active: true,
            startTime: startTime,
            endTime: endTime,
            discountBps: discountBps,
            cap: cap,
            minted: 0,
            leftoverMinted: false
        });

        emit DiscountEventCreated(startTime, endTime, discountBps, cap);
    }

    function endDiscountEvent() external onlyManagerOrOwner {
        require(discountEvent.exists);
        require(discountEvent.active);
        require(block.timestamp > discountEvent.endTime);

        discountEvent.active = false;
        emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
    }

    function ownerMintLeftoverDiscounted() external onlyOwner nonReentrant whenNotPaused {
        require(discountEvent.exists);
        require(block.timestamp > discountEvent.endTime);
        require(!discountEvent.leftoverMinted);

        uint256 leftover;
        if (discountEvent.cap > discountEvent.minted) {
            leftover = discountEvent.cap - discountEvent.minted;
        }
        require(leftover > 0);
        require(totalSupply() + leftover <= MAX_SUPPLY);

        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](leftover);
        for (uint256 i; i < leftover; ) {
            mintedIds[i] = startId + i;
            unchecked {
                ++i;
            }
        }

        discountEvent.leftoverMinted = true;
        discountEvent.minted = discountEvent.cap;

        if (discountEvent.active) {
            discountEvent.active = false;
            emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
        }

        _mint(msg.sender, leftover);

        emit OwnerMinted(msg.sender, leftover);
        emit DiscountLeftoverMinted(leftover);
        emit Minted(msg.sender, mintedIds, 0);
    }

    // ------------ MINT (USDT) ------------

    function mint(uint256 count, uint256 externalId) external nonReentrant whenNotPaused {
        require(count > 0);
        require(totalSupply() + count <= MAX_SUPPLY);
        require(receiverContract != address(0));

        uint256 unitPrice = _currentUnitPrice();
        uint256 totalCost;
        uint256 discountedToApply;

        if (
            discountEvent.exists &&
            discountEvent.active &&
            block.timestamp >= discountEvent.startTime &&
            block.timestamp <= discountEvent.endTime &&
            discountEvent.minted < discountEvent.cap
        ) {
            uint256 remainingDiscount = discountEvent.cap - discountEvent.minted;
            discountedToApply = remainingDiscount < count ? remainingDiscount : count;

            uint256 discountedUnitPrice =
                (unitPrice * (uint256(10000) - discountEvent.discountBps)) / uint256(10000);
            totalCost = discountedToApply * discountedUnitPrice;

            uint256 remainder = count - discountedToApply;
            if (remainder > 0) {
                totalCost += remainder * unitPrice;
            }
        } else {
            totalCost = count * unitPrice;
        }

        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            uint256 capRemaining = phases[activePhaseId].cap - phases[activePhaseId].minted;
            require(capRemaining >= count);
        }

        if (discountedToApply > 0 && discountEvent.active) {
            discountEvent.minted += discountedToApply;
        }
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            phases[activePhaseId].minted += count;
        }

        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](count);
        for (uint256 i; i < count; ) {
            mintedIds[i] = startId + i;
            unchecked {
                ++i;
            }
        }

        uint256 receiverContractCost = totalCost / 2;
        uint256 receiverAddressCost = totalCost - receiverContractCost;

        paymentToken.safeTransferFrom(msg.sender, receiverContract, receiverContractCost);
        paymentToken.safeTransferFrom(msg.sender, receiverAddress, receiverAddressCost);

        _mint(msg.sender, count);

        emit Minted(msg.sender, mintedIds, externalId);
    }

    // ------------ OWNER MINT ------------

    function ownerMint(uint256 count) external onlyOwner whenNotPaused nonReentrant {
        require(count > 0);
        require(totalSupply() + count <= MAX_SUPPLY);

        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](count);
        for (uint256 i; i < count; ) {
            mintedIds[i] = startId + i;
            unchecked {
                ++i;
            }
        }

        _mint(msg.sender, count);

        emit OwnerMinted(msg.sender, count);
        emit Minted(msg.sender, mintedIds, 0);
    }

    // ------------ PAUSE ------------

    function pause() external onlyManagerOrOwner {
        _pause();
    }

    function unpause() external onlyManagerOrOwner {
        _unpause();
    }

    // ------------ ADMIN: RECEIVER / TOKEN ------------

    function setReceiverContract(address newReceiver) external onlyOwner {
        require(newReceiver != address(0));
        address prev = receiverContract;
        receiverContract = newReceiver;
        emit ReceiverContractChanged(prev, newReceiver);
    }

    function setPaymentToken(address newToken) external onlyOwner {
        require(newToken != address(0));
        address prev = address(paymentToken);
        paymentToken = IERC20(newToken);
        emit PaymentTokenChanged(prev, newToken);
    }

    function withdrawERC20(uint256 amount) external onlyOwner nonReentrant {
        uint256 bal = paymentToken.balanceOf(address(this));
        require(amount > 0 && amount <= bal);
        paymentToken.safeTransfer(owner(), amount);
        emit WithdrawERC20(owner(), amount);
    }

    // ------------ ROYALTY ------------

    function setDefaultRoyalty(address receiver, uint96 feeNumerator) external onlyOwner {
        require(receiver != address(0));
        require(feeNumerator <= _feeDenominator());
        _setDefaultRoyalty(receiver, feeNumerator);
        emit DefaultRoyaltySet(receiver, feeNumerator);
    }

    function deleteDefaultRoyalty() external onlyOwner {
        _deleteDefaultRoyalty();
        emit DefaultRoyaltyDeleted();
    }
}
