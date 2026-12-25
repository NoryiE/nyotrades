-- English: every text of NyoTrades Mail. deDE.lua replaces what it has. (A text NyoTrades has already is
-- NyoTrades' own: nt.L.NOTICE_OK, its times.)
local _, ns = ...
local L = ns.L

-- the head and the sums
L.TITLE = 'Mailbox'
L.CLASSIC = 'Classic'
L.CLASSIC_TIP = "Switches to the game's own mailbox window. Its NyoTrades button leads back."
L.BUILD_FAILED = "The mailbox window could not be built: the game's own window stays."
L.GOLD = 'Gold'
L.SALES = 'From sales'
L.COD = 'Cash on delivery'
L.MAILS = 'Mails'
L.MAILS_OF = '%d of %d'
L.ITEMS = 'Items'
L.EXPIRY = 'Next expiry'

-- the sentences
L.S_EXPIRE = '%d mails expire within the next three days. Empty them first.'
L.S_EXPIRE_ONE = 'One mail expires within the next three days. Empty it first.'
L.S_MORE = '%d more mails are waiting. They appear once there is room here.'
L.S_MORE_ONE = 'One more mail is waiting. It appears once there is room here.'
L.S_PENDING = '%s from sales is still on its way.'
L.S_COD = 'You are %s short for all cash on delivery.'
L.S_GAME_RUN = 'The game is opening all mails.'

-- the list
L.COL_SENDER = 'Sender'
L.COL_SUBJECT = 'Subject'
L.COL_AMOUNT = 'Amount'
L.COL_LEFT = 'Time left'
L.UNKNOWN_SENDER = 'Unknown'
L.EMPTY = 'No mail.'
L.K_SOLD = 'Sold'
L.K_PENDING = 'Sold, gold on its way'
L.K_BOUGHT = 'Bought'
L.K_EXPIRED = 'Expired'
L.K_CANCELLED = 'Cancelled'
L.K_OUTBID = 'Outbid'

-- the mail chosen
L.PICK = 'Choose a mail on the left.'
L.PRICE = 'Price'
L.DEPOSIT = 'Deposit'
L.CUT = 'Auction house cut'
L.PAYOUT = 'Payout'
L.DUE = 'Due'
L.PAID = 'Paid'
L.ORDER = "The game's own window shows the text of this crafting order: Classic."
L.TAKE_GOLD = 'Take gold'
L.TAKE_ITEMS = 'Take items'
L.TAKE_COD = 'Pay and take'
L.RETURN = 'Return'
L.DELETE = 'Delete'

-- the runs
L.OPEN_ALL = 'Open all'
L.STOP = 'Stop'
L.WRITE = 'Write mail'
L.R_EMPTIED = '%d mails emptied, %s taken.'
L.R_EMPTIED_ONE = 'One mail emptied, %s taken.'
L.R_ITEMS = '%d mails emptied.'
L.R_ITEMS_ONE = 'One mail emptied.'
L.R_GOLD = 'Gold taken from %d mails: %s.'
L.R_GOLD_ONE = 'Gold taken from one mail: %s.'
L.R_NOTHING = 'Nothing taken.'
L.R_STOPPED = 'Stopped by you.'
L.R_BAGS = 'Stopped: not enough room in your bags.'
L.R_ASKED = 'Stopped: the game has a question first.'
L.R_BROKEN = 'Stopped by the game.'
L.R_LEFT = 'Not all could be emptied.'

-- writing a mail
L.TO = 'Recipient'
L.BODY = 'Message'
L.ATTACH_HINT = 'Right-click an item in your bags to attach it.'
L.SEND_GOLD = 'Send gold'
L.POSTAGE = 'Postage'
L.SEND = 'Send'
L.DISCARD = 'Discard'
L.REPLY = 'Reply'
L.REPLY_ASK = 'This discards your draft. Reply?'
L.S_COD_MAX = 'Cash on delivery goes up to %s at most.'
L.S_COD_AMOUNT = 'Cash on delivery needs an amount.'
L.COD_ITEM = 'Cash on delivery needs an attached item.'
L.COD_OFF = 'The game does not allow cash on delivery right now.'
L.COD_GOLD = 'The amount entered stays gold sent along.'
L.R_SENT = 'The mail is sent.'
L.FAILED_SEND = 'The mail could not be sent.'

-- the dialogs
L.CANCEL = 'Cancel'
L.DELETE_ASK = 'Delete this mail? This cannot be undone.'
L.DELETE_ASK_FULL = 'Delete this mail and all it holds? This cannot be undone.'
L.COD_ASK = 'Accept the items for %s cash on delivery?'
L.FAILED = 'That did not work'
L.FAILED_BAGS = 'There is not enough room in your bags.'
L.FAILED_GOLD = 'You do not have enough gold for it.'
L.FAILED_MAIL = 'The game did not accept that. Try it again.'
L.CHANGED = 'The mailbox has changed. Choose the mail again.'
