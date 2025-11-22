// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/*
  NFTCollection.sol - Remix-ready, USDT payments forwarded to a receiver contract
  - ERC721A (chiru-labs)
  - Operator Filter (OpenSea) DefaultOperatorFilterer
  - AccessControl + Ownable
  - Pausable, ReentrancyGuard
  - Payments in ERC20 (USDT) via SafeERC20
  - DiscountEvent (single active)
  - Phased pricing (phase-specific cap enforced)
  - ownerMint always available
  - owner can mint leftover discounted tokens for free after event ended
  - manual reveal (unrevealedURI until reveal)
  - token ids start at 0
  - mint(uint256 count, uint256 externalId) emits Minted(minter, tokenIds[], externalId)
  - Payment route: user -> (transferFrom) -> receiverContract (address settable by owner)
*/

import "https://raw.githubusercontent.com/chiru-labs/ERC721A/main/contracts/ERC721A.sol";

import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/token/ERC20/IERC20.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/token/ERC20/utils/SafeERC20.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/access/Ownable.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/access/AccessControl.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/security/ReentrancyGuard.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/security/Pausable.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/utils/Strings.sol";
import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/utils/Address.sol";

import "https://raw.githubusercontent.com/ProjectOpenSea/operator-filter-registry/main/src/DefaultOperatorFilterer.sol";
import "https://raw.githubusercontent.com/ProjectOpenSea/operator-filter-registry/main/src/IOperatorFilterRegistry.sol";


// import "ERC721A/contracts/ERC721A.sol";

// import "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
// import "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
// import "openzeppelin-contracts/contracts/access/Ownable.sol";
// import "openzeppelin-contracts/contracts/access/AccessControl.sol";
// import "openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
// import "openzeppelin-contracts/contracts/utils/Pausable.sol";
// import "openzeppelin-contracts/contracts/utils/Strings.sol";
// import "openzeppelin-contracts/contracts/utils/Address.sol";

// import "operator-filter-registry/src/DefaultOperatorFilterer.sol";
// import "operator-filter-registry/src/IOperatorFilterRegistry.sol";




contract NFTCollection is
    ERC721A,
    Ownable,
    AccessControl,
    ReentrancyGuard,
    Pausable,
    DefaultOperatorFilterer
{
    using Strings for uint256;
    using Address for address;
    using SafeERC20 for IERC20;

    // ----- CONSTANTS -----
    uint256 public constant MAX_SUPPLY = 10000;

    // ----- PAYMENT TOKEN (USDT) + RECEIVER -----
    IERC20 public paymentToken;          // USDT token contract (set in constructor or via setPaymentToken)
    address public receiverContract;     // address where payments are forwarded

    // ----- METADATA -----
    string private baseURI;
    string private unrevealedURI;
    bool public revealed = false;

    // ----- PRICING / PHASES -----
    struct Phase {
        uint256 price; // price per token in payment token smallest unit (e.g., USDT 6 decimals)
        uint256 cap;   // how many tokens can be minted under this phase
        uint256 minted; // how many minted in this phase
        bool exists;
    }
    mapping(uint256 => Phase) public phases; // phaseId -> Phase
    uint256 public activePhaseId; // 0 = no active phase
    uint256 public globalPrice; // fallback price per token (in payment token smallest unit)

    // ----- DISCOUNT EVENT (single active event) -----
    struct DiscountEvent {
        bool active;
        uint256 startTime;
        uint256 endTime;
        uint256 discountBps; // basis points, 2000 = 20%
        uint256 cap;         // how many tokens discounted in this event
        uint256 minted;      // how many minted under the discount
    }
    DiscountEvent public discountEvent;

    // ----- ROLES -----
    bytes32 public constant MANAGER_ROLE = keccak256("MANAGER_ROLE");

    // ----- EVENTS -----
    event PriceChanged(uint256 newPrice);
    event PhaseSet(uint256 phaseId, uint256 price, uint256 cap);
    event ActivePhaseChanged(uint256 phaseId);
    event BaseURIChanged(string newBaseURI);
    event UnrevealedURIChanged(string newURI);
    event Revealed();
    event DiscountEventCreated(uint256 startTime, uint256 endTime, uint256 discountBps, uint256 cap);
    event DiscountEventEnded(uint256 mintedDuringEvent, uint256 cap);
    event Minted(address indexed minter, uint256[] tokenIds, uint256 externalId);
    event OwnerMinted(address indexed owner, uint256 quantity);
    event ReceiverContractChanged(address indexed prevReceiver, address indexed newReceiver);
    event PaymentTokenChanged(address indexed prevToken, address indexed newToken);
    event WithdrawERC20(address indexed to, uint256 amount);

    /**
     * @param _name token name
     * @param _symbol token symbol
     * @param _unrevealedURI URI returned for all tokens before reveal (e.g., ipfs://hidden.json)
     * @param _initialPrice initial global price per token (in payment token smallest unit)
     * @param _usdtAddress payment token address (USDT on chain or mock for tests)
     * @param _receiverContract address that will receive the payments directly
     */
    constructor(
        string memory _name,
        string memory _symbol,
        string memory _unrevealedURI,
        uint256 _initialPrice,
        address _usdtAddress,
        address _receiverContract
    )
        ERC721A(_name, _symbol)
        DefaultOperatorFilterer() // Pass the required arguments here if any
        AccessControl()
        // Ownable msg.sender by default
    {
        unrevealedURI = _unrevealedURI;
        globalPrice = _initialPrice;

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(MANAGER_ROLE, msg.sender);

        require(_usdtAddress != address(0), "payment token zero");
        paymentToken = IERC20(_usdtAddress);

        require(_receiverContract != address(0), "receiver zero");
        receiverContract = _receiverContract;
    }

    // ----- INTERFACES & OVERRIDES -----
    function supportsInterface(bytes4 interfaceId) public view override(ERC721A, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }

    // token ids start at 0
    function _startTokenId() internal pure override returns (uint256) {
        return 0;
    }

    // Operator filter overrides: ensure marketplace/operator filtering
    function setApprovalForAll(address operator, bool approved)
        public
        override(ERC721A)
        onlyAllowedOperatorApproval(operator)
    {
        super.setApprovalForAll(operator, approved);
    }

    function approve(address operator, uint256 tokenId)
        public
        payable
        virtual
        override(ERC721A)
        onlyAllowedOperatorApproval(operator)
    {
        super.approve(operator, tokenId);
    }

    function transferFrom(address from, address to, uint256 tokenId)
        public
        override(ERC721A)
        payable
        onlyAllowedOperator(from)
    {
        super.transferFrom(from, to, tokenId);
    }

    function safeTransferFrom(address from, address to, uint256 tokenId)
        public
        override(ERC721A)
        payable
        onlyAllowedOperator(from)
    {
        super.safeTransferFrom(from, to, tokenId);
    }

    function safeTransferFrom(address from, address to, uint256 tokenId, bytes memory data)
        public
        override(ERC721A)
        payable
        onlyAllowedOperator(from)
    {
        super.safeTransferFrom(from, to, tokenId, data);
    }

    // ----- MODIFIERS -----
    modifier onlyManagerOrOwner() {
        require(owner() == _msgSender() || hasRole(MANAGER_ROLE, _msgSender()), "Not owner/manager");
        _;
    }

    // ----- METADATA / REVEAL -----
    function setBaseURI(string calldata _baseURI) external onlyManagerOrOwner {
        baseURI = _baseURI;
        emit BaseURIChanged(_baseURI);
    }

    function setUnrevealedURI(string calldata _uri) external onlyManagerOrOwner {
        unrevealedURI = _uri;
        emit UnrevealedURIChanged(_uri);
    }

    function reveal() external onlyManagerOrOwner {
        revealed = true;
        emit Revealed();
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        require(_exists(tokenId), "URI query for nonexistent token");
        if (!revealed) {
            return unrevealedURI;
        }
        return string(abi.encodePacked(baseURI, _toString(tokenId), ".json"));
    }

    // ----- PHASES / PRICING -----
    function setPhase(uint256 phaseId, uint256 price, uint256 cap) external onlyManagerOrOwner {
        require(cap > 0, "cap>0");
        phases[phaseId] = Phase({price: price, cap: cap, minted: 0, exists: true});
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
        globalPrice = price;
        emit PriceChanged(price);
    }

    function _currentUnitPrice() internal view returns (uint256) {
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            return phases[activePhaseId].price;
        }
        return globalPrice;
    }

    // ----- DISCOUNT EVENT -----
    function createDiscountEvent(
        uint256 startTime,
        uint256 endTime,
        uint256 discountBps,
        uint256 cap
    ) external onlyManagerOrOwner whenNotPaused {
        require(startTime < endTime, "start>=end");
        require(discountBps > 0 && discountBps < 10000, "invalid discount");
        require(cap > 0, "cap>0");
        discountEvent = DiscountEvent({active: true, startTime: startTime, endTime: endTime, discountBps: discountBps, cap: cap, minted: 0});
        emit DiscountEventCreated(startTime, endTime, discountBps, cap);
    }

    function endDiscountEvent() external onlyManagerOrOwner {
        require(discountEvent.active, "no active event");
        discountEvent.active = false;
        emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
    }

    // owner can mint leftover discounted tokens for free after event ended
    function ownerMintLeftoverDiscounted() external onlyOwner nonReentrant whenNotPaused {
        require(!discountEvent.active, "event active");
        uint256 leftover = discountEvent.cap > discountEvent.minted ? discountEvent.cap - discountEvent.minted : 0;
        require(leftover > 0, "no leftover");
        require(totalSupply() + leftover <= MAX_SUPPLY, "exceeds max supply");

        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](leftover);
        for (uint256 i = 0; i < leftover; i++) mintedIds[i] = startId + i;

        _mint(msg.sender, leftover);

        emit OwnerMinted(msg.sender, leftover);
        emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
    }

    // ----- MINTING (USDT payment forwarded to receiverContract) -----
    /**
     * mint(count, externalId)
     * - collects payment in paymentToken (USDT) using safeTransferFrom from the buyer
     * - forwards payment directly to receiverContract
     * - pricing: active phase price or global price; discount event may reduce price for some units up to cap
     * - enforces phase cap if active (phases[phaseId].cap)
     * - emits Minted(minter, tokenIds[], externalId)
     *
     * Flow: Checks -> Effects (update counters) -> Interaction (token transfer) -> Mint
     */
    function mint(uint256 count, uint256 externalId) external nonReentrant whenNotPaused {
        require(count > 0, "count>0");
        require(totalSupply() + count <= MAX_SUPPLY, "exceeds max supply");
        require(receiverContract != address(0), "receiver not set");

        uint256 unitPrice = _currentUnitPrice();
        uint256 totalCost = 0;
        uint256 discountedToApply = 0;

        // Determine discount applicability
        if (discountEvent.active) {
            uint256 ts = block.timestamp;
            if (ts >= discountEvent.startTime && ts <= discountEvent.endTime && discountEvent.minted < discountEvent.cap) {
                uint256 remainingDiscount = discountEvent.cap - discountEvent.minted;
                discountedToApply = remainingDiscount < count ? remainingDiscount : count;

                uint256 discountedUnitPrice = (unitPrice * (10000 - discountEvent.discountBps)) / 10000;
                totalCost = discountedToApply * discountedUnitPrice;

                uint256 remainder = count - discountedToApply;
                totalCost += remainder * unitPrice;
            } else {
                discountedToApply = 0;
                totalCost = count * unitPrice;
            }
        } else {
            totalCost = count * unitPrice;
        }

        // Enforce active phase cap if any
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            uint256 capRemaining = phases[activePhaseId].cap - phases[activePhaseId].minted;
            require(capRemaining >= count, "phase cap exceeded");
        }

        // --- EFFECTS ---
        if (discountedToApply > 0 && discountEvent.active) {
            discountEvent.minted += discountedToApply;
        }
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            phases[activePhaseId].minted += count;
        }

        // prepare token IDs for event emit
        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](count);
        for (uint256 i = 0; i < count; i++) mintedIds[i] = startId + i;

        // --- INTERACTIONS: transfer USDT from buyer straight to receiverContract ---
        // Buyer must approve this contract to spend `totalCost` USDT beforehand.
        paymentToken.safeTransferFrom(msg.sender, receiverContract, totalCost);

        // mint tokens to buyer
        _mint(msg.sender, count);

        emit Minted(msg.sender, mintedIds, externalId);
    }

    // ----- OWNER MINT (always available) -----
    function ownerMint(uint256 count) external onlyOwner whenNotPaused nonReentrant {
        require(count > 0, "count>0");
        require(totalSupply() + count <= MAX_SUPPLY, "exceeds max supply");

        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](count);
        for (uint256 i = 0; i < count; i++) mintedIds[i] = startId + i;

        _mint(msg.sender, count);

        emit OwnerMinted(msg.sender, count);
        emit Minted(msg.sender, mintedIds, 0);
    }

    // ----- PAUSE / UNPAUSE -----
    function pause() external onlyManagerOrOwner {
        _pause();
    }

    function unpause() external onlyManagerOrOwner {
        _unpause();
    }

    // ----- RECEIVER / PAYMENT TOKEN ADMIN -----
    /// change the receiver contract where payments are forwarded
    function setReceiverContract(address _receiver) external onlyOwner {
        require(_receiver != address(0), "zero");
        address prev = receiverContract;
        receiverContract = _receiver;
        emit ReceiverContractChanged(prev, _receiver);
    }

    /// change the payment ERC20 token (e.g., replace USDT)
    function setPaymentToken(address _token) external onlyOwner {
        require(_token != address(0), "zero");
        address prev = address(paymentToken);
        paymentToken = IERC20(_token);
        emit PaymentTokenChanged(prev, _token);
    }

    // emergency withdraw: transfer any ERC20 balance (of paymentToken) held by this contract to owner
    function withdrawERC20(uint256 amount) external onlyOwner nonReentrant {
        uint256 bal = paymentToken.balanceOf(address(this));
        require(bal >= amount && amount > 0, "invalid amount");
        SafeERC20.safeTransfer(IERC20(paymentToken), owner(), amount);
        emit WithdrawERC20(owner(), amount);
    }

    // ----- UTIL -----
    function nextTokenId() external view returns (uint256) {
        return _nextTokenId();
    }

    // Allow manager role management by owner
    function grantManager(address account) external onlyOwner {
        grantRole(MANAGER_ROLE, account);
    }

    function revokeManager(address account) external onlyOwner {
        revokeRole(MANAGER_ROLE, account);
    }

    // receive / fallback - contract shouldn't be used for ETH, but allow fallback to accept ETH if someone sends
    receive() external payable {}
    fallback() external payable {}
}
