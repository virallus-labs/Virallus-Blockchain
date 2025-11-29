// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/*
  NFTCollection – Dev/Test Version (with key error messages)
  - Single contract:
    * ERC721A + ERC2981
    * USDT payments
    * Global price + phases
    * Single discount event
    * ownerMint (free)
    * reveal / metadata
    * Pausable, ReentrancyGuard
  - Only critical requires have short English messages.
*/

import "https://raw.githubusercontent.com/chiru-labs/ERC721A/main/contracts/ERC721A.sol";

import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/token/ERC20/IERC20.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/token/ERC20/utils/SafeERC20.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/access/Ownable.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/security/ReentrancyGuard.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/security/Pausable.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/token/common/ERC2981.sol";

contract NFTCollectionDev is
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
        uint256 discountBps;   // 20% = 2000, 50% = 5000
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
        string memory _name,
        string memory _symbol,
        string memory _unrevealedURI,
        uint256 _initialPrice,
        address _usdtAddress,
        address _receiverContract,
        address _royaltyReceiver,
        uint96 _royaltyBps
    ) ERC721A(_name, _symbol) {
        unrevealedURI = _unrevealedURI;
        globalPrice = _initialPrice;

        require(_usdtAddress != address(0), "payment token zero");
        paymentToken = IERC20(_usdtAddress);

        require(_receiverContract != address(0), "receiver zero");
        receiverContract = _receiverContract;

        if (_royaltyReceiver != address(0) && _royaltyBps <= _feeDenominator()) {
            _setDefaultRoyalty(_royaltyReceiver, _royaltyBps);
            emit DefaultRoyaltySet(_royaltyReceiver, _royaltyBps);
        }
    }

    // --------- INTERFACES & BASICS ---------

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721A, ERC2981)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }

    function _startTokenId() internal pure override returns (uint256) {
        return 0;
    }

    modifier onlyManagerOrOwner() {
        require(owner() == _msgSender(), "not owner");
        _;
    }

    // --------- METADATA / REVEAL ---------

    function setBaseURI(string calldata _baseURI) external onlyManagerOrOwner {
        baseURI = _baseURI;
        emit BaseURIChanged(_baseURI);
    }

    function setUnrevealedURI(string calldata _uri) external onlyManagerOrOwner {
        unrevealedURI = _uri;
        emit UnrevealedURIChanged(_uri);
    }

    function reveal() external onlyManagerOrOwner {
        require(!revealed, "already revealed");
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

    // --------- PHASES / PRICING ---------

    function setPhase(uint256 phaseId, uint256 price, uint256 cap) external onlyManagerOrOwner {
        require(cap > 0, "cap>0");
        phases[phaseId] = Phase(price, cap, 0, true);
        emit PhaseSet(phaseId, price, cap);
    }

    function setActivePhase(uint256 phaseId) external onlyManagerOrOwner {
        require(phases[phaseId].exists, "phase missing");
        activePhaseId = phaseId;
        emit ActivePhaseChanged(phaseId);
    }

    function clearActivePhase() external onlyManagerOrOwner {
        activePhaseId = 0;
        emit ActivePhaseChanged(0);
    }

    function setGlobalPrice(uint256 price) external onlyManagerOrOwner {
        require(price > 0, "price zero");
        globalPrice = price;
        emit PriceChanged(price);
    }

    function _currentUnitPrice() internal view returns (uint256) {
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            return phases[activePhaseId].price;
        }
        return globalPrice;
    }

    // --------- DISCOUNT EVENT ---------

    function createDiscountEvent(
        uint256 startTime,
        uint256 endTime,
        uint256 discountBps,
        uint256 cap
    ) external onlyManagerOrOwner whenNotPaused {
        require(startTime < endTime, "invalid time");
        require(discountBps > 0 && discountBps < _feeDenominator(), "invalid bps");
        require(cap > 0, "cap>0");
        require(totalSupply() + cap <= MAX_SUPPLY, "cap>remaining");

        if (discountEvent.exists) {
            require(
                !discountEvent.active || block.timestamp > discountEvent.endTime,
                "prev not finished"
            );
        }

        discountEvent = DiscountEvent(
            true,
            true,
            startTime,
            endTime,
            discountBps,
            cap,
            0,
            false
        );

        emit DiscountEventCreated(startTime, endTime, discountBps, cap);
    }

    function endDiscountEvent() external onlyManagerOrOwner {
        require(discountEvent.exists, "no event");
        require(discountEvent.active, "not active");
        require(block.timestamp > discountEvent.endTime, "not ended");

        discountEvent.active = false;
        emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
    }

    function ownerMintLeftoverDiscounted() external onlyOwner nonReentrant whenNotPaused {
        require(discountEvent.exists, "no event");
        require(block.timestamp > discountEvent.endTime, "not ended");
        require(!discountEvent.leftoverMinted, "leftover minted");

        uint256 leftover;
        if (discountEvent.cap > discountEvent.minted) {
            leftover = discountEvent.cap - discountEvent.minted;
        }
        require(leftover > 0, "no leftover");
        require(totalSupply() + leftover <= MAX_SUPPLY, "exceeds max");

        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](leftover);
        for (uint256 i; i < leftover; ) {
            mintedIds[i] = startId + i;
            unchecked { ++i; }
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

    // --------- MINT (USDT PAYMENT) ---------

    function mint(uint256 count, uint256 externalId) external nonReentrant whenNotPaused {
        require(count > 0, "count>0");
        require(totalSupply() + count <= MAX_SUPPLY, "exceeds max");
        require(receiverContract != address(0), "receiver not set");

        uint256 unitPrice = _currentUnitPrice();
        require(unitPrice > 0, "unitPrice zero");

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
            require(capRemaining >= count, "phase cap");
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
            unchecked { ++i; }
        }

        require(totalCost > 0, "cost zero");
        paymentToken.safeTransferFrom(msg.sender, receiverContract, totalCost);

        _mint(msg.sender, count);

        emit Minted(msg.sender, mintedIds, externalId);
    }

    // --------- OWNER MINT (FREE) ---------

    function ownerMint(uint256 count) external onlyOwner whenNotPaused nonReentrant {
        require(count > 0, "count>0");
        require(totalSupply() + count <= MAX_SUPPLY, "exceeds max");

        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](count);
        for (uint256 i; i < count; ) {
            mintedIds[i] = startId + i;
            unchecked { ++i; }
        }

        _mint(msg.sender, count);

        emit OwnerMinted(msg.sender, count);
        emit Minted(msg.sender, mintedIds, 0);
    }

    // --------- PAUSE ---------

    function pause() external onlyManagerOrOwner {
        _pause();
    }

    function unpause() external onlyManagerOrOwner {
        _unpause();
    }

    // --------- RECEIVER / PAYMENT TOKEN ADMIN ---------

    function setReceiverContract(address _receiver) external onlyOwner {
        require(_receiver != address(0), "receiver zero");
        address prev = receiverContract;
        receiverContract = _receiver;
        emit ReceiverContractChanged(prev, _receiver);
    }

    function setPaymentToken(address _token) external onlyOwner {
        require(_token != address(0), "token zero");
        address prev = address(paymentToken);
        paymentToken = IERC20(_token);
        emit PaymentTokenChanged(prev, _token);
    }

    function withdrawERC20(uint256 amount) external onlyOwner nonReentrant {
        uint256 bal = paymentToken.balanceOf(address(this));
        require(amount > 0, "amount zero");
        require(amount <= bal, "amount>balance");
        paymentToken.safeTransfer(owner(), amount);
        emit WithdrawERC20(owner(), amount);
    }

    // --------- ROYALTY ---------

    function setDefaultRoyalty(address receiver, uint96 feeNumerator) external onlyOwner {
        require(receiver != address(0), "royalty receiver zero");
        require(feeNumerator <= _feeDenominator(), "royalty too high");
        _setDefaultRoyalty(receiver, feeNumerator);
        emit DefaultRoyaltySet(receiver, feeNumerator);
    }

    function deleteDefaultRoyalty() external onlyOwner {
        _deleteDefaultRoyalty();
        emit DefaultRoyaltyDeleted();
    }
}
