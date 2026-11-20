-- | Where the server reads its @_redirects@ from.
module Source
    ( Source (..)
    , Repository (fullName)
    , parseRepository
    ) where

import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Text (Text)
import Data.Text qualified as T

import GitRefs

-- | A GitHub repository and the ref whose @_redirects@ is served.
data Source = Source
    { repository :: Repository
    , ref :: RefName
    }

-- | A GitHub repository, as @owner/name@.
newtype Repository = Repository {fullName :: Text}

-- | An @owner/name@ pair of letters, digits, @.@, @-@ and @_@, which can go
-- into a URL as it is.
parseRepository :: Text -> Maybe Repository
parseRepository t = case T.splitOn "/" t of
    [owner, name] | all isPart [owner, name] -> Just (Repository t)
    _ -> Nothing
  where
    isPart p = not (T.null p) && p `notElem` [".", ".."] && T.all isNameChar p
    isNameChar c = isAsciiUpper c || isAsciiLower c || isDigit c || c `elem` ("._-" :: String)
